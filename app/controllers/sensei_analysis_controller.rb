# frozen_string_literal: true

# Manual trigger. The issue page and the API both use it when somebody wants an
# analysis now instead of waiting for the next save. Runs the provider inline so
# the caller gets the proposals that were created.
class SenseiAnalysisController < ApplicationController
  before_action :find_sensei_project
  before_action :find_sensei_issue
  before_action :authorize_analysis

  accept_api_auth :create

  def create
    unless RedmineSensei.enabled?
      return respond_failure('Sensei is disabled in the plugin settings', :unprocessable_entity)
    end

    rules = SenseiRule.enabled.for_project(@project).to_a
    return respond_failure('no enabled Sensei rule applies to this project', :unprocessable_entity) if rules.empty?

    # Queued unless the caller asks otherwise: an inline provider call can
    # outlive the web timeout, and `async=0` is the explicit opt-out.
    queued = params[:async].to_s.strip != '0'
    if queued
      RedmineSensei::AnalyzeIssueJob.perform_later(@issue.id, 'manual')
      return respond_to do |format|
        format.html { redirect_to project_sensei_proposals_path(@project) }
        format.json { render :json => { :queued => true, :issue_id => @issue.id }, :status => :accepted }
      end
    end

    proposals = rules.filter_map do |rule|
      RedmineSensei::Analyzer.new(:rule => rule, :issue => @issue).call
    end

    @proposals = proposals
    respond_to do |format|
      format.html { redirect_to project_sensei_proposals_path(@project) }
      format.json do
        render :json => {
          :proposals_created => proposals.size,
          :ids => proposals.map(&:id)
        }, :status => :created
      end
    end
  end

  private

  def find_sensei_project
    @project = Project.find_by(:id => params[:project_id]) ||
               Project.find_by(:identifier => params[:project_id].to_s)
    render_404 if @project.nil?
  end

  def find_sensei_issue
    @issue = @project.issues.find_by(:id => params[:issue_id])
    render_404 if @issue.nil?
  end

  def authorize_analysis
    return if User.current.allowed_to?({ :controller => 'sensei_analysis', :action => 'create' }, @project)

    deny_access
  end

  def respond_failure(message, status)
    respond_to do |format|
      format.html do
        flash[:error] = message
        redirect_to issue_path(@issue)
      end
      format.json { render :json => { :errors => [message] }, :status => status }
    end
  end
end
