# frozen_string_literal: true

# Admin surface for skills. Code-registered skills are listed read-only: they are
# shipped by a plugin, so editing them here would be a lie that a reload erases.
class SenseiSkillsController < ApplicationController
  layout 'admin'

  before_action :require_admin
  before_action :find_skill, :only => [:edit, :update, :destroy]

  def index
    @code_skills = RedmineSensei::SkillRegistry.code_skills.values.sort_by(&:key)
    @database_skills = SenseiSkill.order(:key).to_a
    @known_tools = RedmineSensei::Tools.names
    @usage = SenseiRule.where.not(:skill_key => [nil, '']).group(:skill_key).count
    @rules = SenseiRule.order(:name).to_a
    @per_project = SenseiSkillProject.all.group_by(&:skill_key)
                                     .transform_values { |rows| rows.map(&:project_id) }
  end

  def new
    @skill = SenseiSkill.new(:read_only => true, :enabled => true, :kind => 'field_edit')
  end

  def create
    @skill = SenseiSkill.new(skill_params)
    if @skill.save
      flash[:notice] = l(:notice_sensei_skill_created)
      redirect_to sensei_skills_path
    else
      render :action => 'new'
    end
  end

  def edit
  end

  def update
    @skill.attributes = skill_params
    if @skill.save
      flash[:notice] = l(:notice_sensei_skill_updated)
      redirect_to sensei_skills_path
    else
      render :action => 'edit'
    end
  end

  def destroy
    @skill.destroy
    flash[:notice] = l(:notice_sensei_skill_deleted)
    redirect_to sensei_skills_path
  end

  # Which projects may use one skill. A skill is registered globally; this is the
  # per-project permission, and it is addressed by key because a code skill has no
  # database id.
  def projects
    return render_404 unless known_skill?

    @skill = RedmineSensei.skill(params[:skill_key].to_s)
    @project_ids = SenseiSkillProject.project_ids_for(@skill.key)
    @projects = Project.active.has_module(:sensei).order(:name).to_a
  end

  def update_projects
    return render_404 unless known_skill?

    key = params[:skill_key].to_s
    SenseiSkillProject.replace_for!(key, params[:project_ids])
    flash[:notice] = l(:notice_sensei_skill_projects_updated)
    redirect_to sensei_skills_path
  end

  # Test invoke: runs the skill once against an issue and shows the outcome. It
  # never stores a proposal, so pressing the button cannot create review work.
  def invoke
    key = params[:skill_key].to_s
    unless RedmineSensei.skill?(key)
      render_404
      return
    end
    @skill = RedmineSensei.skill(key)

    issue = Issue.find_by(:id => params[:issue_id].to_i)
    rule = SenseiRule.find_by(:id => params[:rule_id].to_i)

    if issue.nil? || rule.nil?
      flash[:error] = l(:error_sensei_invoke_needs_issue_and_rule)
      redirect_to sensei_skills_path
      return
    end

    outcome = RedmineSensei::SkillRunner.new(@skill, :issue => issue, :user => User.current)
                                         .call(:rule => rule, :persist => false)
    @outcome = outcome
    @issue = issue
    @rule = rule
    render :action => 'invoke'
  end

  private

  def known_skill?
    RedmineSensei.skill?(params[:skill_key].to_s)
  end

  def find_skill
    @skill = SenseiSkill.find_by(:id => params[:id])
    render_404 if @skill.nil?
  end

  def skill_params
    permitted = params.require(:sensei_skill).permit(
      :key, :label, :description, :kind, :instruction, :read_only, :enabled,
      :examples, { :tools => [] }
    )
    permitted[:read_only] = permitted[:read_only].to_s == '1' if permitted.key?(:read_only)
    permitted[:enabled] = permitted[:enabled].to_s == '1' if permitted.key?(:enabled)
    permitted
  end
end
