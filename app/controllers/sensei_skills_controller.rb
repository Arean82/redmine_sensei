# frozen_string_literal: true

# Admin surface for skills. Code-registered skills are listed read-only: they are
# shipped by a plugin, so editing them here would be a lie that a reload erases.
class SenseiSkillsController < ApplicationController
  accept_api_auth :index, :create, :update, :destroy, :projects, :update_projects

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

    respond_to do |format|
      format.html
      format.json { render :json => skill_index_json }
    end
  end

  def new
    @skill = SenseiSkill.new(:read_only => true, :enabled => true, :kind => 'field_edit')
  end

  def create
    @skill = SenseiSkill.new(skill_params)
    if @skill.save
      flash[:notice] = l(:notice_sensei_skill_created)
      respond_to do |format|
        format.html { redirect_to sensei_skills_path }
        format.json { render :json => skill_json(@skill), :status => :created }
      end
    else
      respond_to do |format|
        format.html { render :action => 'new' }
        format.json { render :json => { :errors => @skill.errors.full_messages }, :status => :unprocessable_entity }
      end
    end
  end

  def edit
  end

  def update
    @skill.attributes = skill_params
    if @skill.save
      flash[:notice] = l(:notice_sensei_skill_updated)
      respond_to do |format|
        format.html { redirect_to sensei_skills_path }
        format.json { render :json => skill_json(@skill) }
      end
    else
      respond_to do |format|
        format.html { render :action => 'edit' }
        format.json { render :json => { :errors => @skill.errors.full_messages }, :status => :unprocessable_entity }
      end
    end
  end

  def destroy
    @skill.destroy
    flash[:notice] = l(:notice_sensei_skill_deleted)
    respond_to do |format|
      format.html { redirect_to sensei_skills_path }
      format.json { head :no_content }
    end
  end

  # Which projects may use one skill. A skill is registered globally; this is the
  # per-project permission, and it is addressed by key because a code skill has no
  # database id.
  def projects
    return render_404 unless known_skill?

    @skill = RedmineSensei.skill(params[:skill_key].to_s)
    @project_ids = SenseiSkillProject.project_ids_for(@skill.key)
    @projects = Project.active.has_module(:sensei).order(:name).to_a

    respond_to do |format|
      format.html
      format.json do
        render :json => {
          :skill_key => @skill.key,
          :project_ids => @project_ids,
          :projects => @projects.map { |project| { :id => project.id, :name => project.name } }
        }
      end
    end
  end

  def update_projects
    return render_404 unless known_skill?

    key = params[:skill_key].to_s
    SenseiSkillProject.replace_for!(key, params[:project_ids])
    flash[:notice] = l(:notice_sensei_skill_projects_updated)
    respond_to do |format|
      format.html { redirect_to sensei_skills_path }
      format.json do
        render :json => {
          :skill_key => key,
          :project_ids => SenseiSkillProject.project_ids_for(key)
        }
      end
    end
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

  def skill_json(skill)
    {
      :id => skill.id,
      :key => skill.key,
      :label => skill.label,
      :description => skill.description,
      :kind => skill.kind,
      :instruction => skill.instruction,
      :read_only => skill.read_only,
      :enabled => skill.enabled,
      :created_at => skill.created_at,
      :updated_at => skill.updated_at
    }
  end

  def skill_index_json
    {
      :code_skills => @code_skills.map { |skill| { :key => skill.key, :label => skill.label, :kind => skill.kind } },
      :database_skills => @database_skills.map { |skill| skill_json(skill) },
      :known_tools => @known_tools,
      :usage => @usage,
      :per_project => @per_project
    }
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
