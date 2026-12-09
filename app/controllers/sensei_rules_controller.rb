# frozen_string_literal: true

class SenseiRulesController < ApplicationController
  accept_api_auth :index, :create, :update, :destroy

  layout 'admin'

  before_action :require_admin
  before_action :find_rule, :only => [:edit, :update, :destroy]

  def index
    # Reconciles the mode the plugin last saw with the one stored now, so a change
    # made on the settings page leaves an audit entry without patching Redmine's
    # settings controller.
    RedmineSensei::ModeAudit.observe!

    @rules = SenseiRule.order(:name).includes(:project).to_a
    @pending_counts = SenseiProposal.pending.group(:rule_id).count
    @last_runs = SenseiRun.where(:rule_id => @rules.map(&:id)).order(:id)
                          .each_with_object({}) { |run, memo| memo[run.rule_id] = run }
    @rejection_counts = SenseiProposal.rejection_reason_counts

    respond_to do |format|
      format.html
      format.json { render :json => @rules.map { |rule| rule_json(rule) } }
    end
  end

  def new
    @rule = SenseiRule.new(
      :trigger_event => 'issue_created',
      :enabled => true,
      :allowed_fields => %w[priority_id assigned_to_id]
    )
  end

  def create
    @rule = SenseiRule.new(:author_id => User.current.id)
    @rule.attributes = rule_params.to_h
    if @rule.save
      flash[:notice] = l(:notice_sensei_rule_created)
      respond_to do |format|
        format.html { redirect_to sensei_rules_path }
        format.json { render :json => rule_json(@rule), :status => :created }
      end
    else
      respond_to do |format|
        format.html { render :action => 'new' }
        format.json { render :json => { :errors => @rule.errors.full_messages }, :status => :unprocessable_entity }
      end
    end
  end

  def edit
  end

  def update
    @rule.attributes = rule_params.to_h
    if @rule.save
      flash[:notice] = l(:notice_sensei_rule_updated)
      respond_to do |format|
        format.html { redirect_to sensei_rules_path }
        format.json { render :json => rule_json(@rule) }
      end
    else
      respond_to do |format|
        format.html { render :action => 'edit' }
        format.json { render :json => { :errors => @rule.errors.full_messages }, :status => :unprocessable_entity }
      end
    end
  end

  def destroy
    @rule.destroy
    flash[:notice] = l(:notice_sensei_rule_deleted)
    respond_to do |format|
      format.html { redirect_to sensei_rules_path }
      format.json { head :no_content }
    end
  end

  def rule_json(rule)
    {
      :id => rule.id,
      :name => rule.name,
      :project_id => rule.project_id,
      :trigger_event => rule.trigger_event,
      :instruction => rule.instruction,
      :allowed_fields => rule.allowed_fields,
      :enabled => rule.enabled,
      :auto_apply => rule.auto_apply,
      :author_id => rule.author_id,
      :created_at => rule.created_at,
      :updated_at => rule.updated_at
    }
  end

  private

  def find_rule
    @rule = SenseiRule.find_by(:id => params[:id])
    render_404 if @rule.nil?
  end

  def rule_params
    permitted = params.require(:sensei_rule).permit(
      :name, :project_id, :trigger_event, :instruction, :enabled, :auto_apply, :target_type,
      :kind, :skill_key,
      :daily_call_limit, :daily_token_limit, :stale_days, :cooldown_days,
      :allowed_fields => [], :tools => []
    )
    permitted[:enabled] = permitted[:enabled].to_s == '1' if permitted.key?(:enabled)
    permitted[:auto_apply] = permitted[:auto_apply].to_s == '1' if permitted.key?(:auto_apply)
    permitted
  end
end
