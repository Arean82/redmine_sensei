# frozen_string_literal: true

class SenseiProposalsController < ApplicationController
  menu_item :sensei_proposals

  helper :issues
  helper :projects

  before_action :find_project_from_params
  before_action :find_proposal, :only => [:show, :approve, :reject, :revert]
  # Authorization lives in before_actions, not inside the actions: a failed
  # check renders a response, and Rails only stops the chain for a filter, not
  # for a call made inside the action body.
  before_action :authorize_index, :only => [:index]
  before_action :authorize_view, :only => [:show]
  before_action :authorize_review, :only => [:approve, :reject, :revert]

  accept_api_auth :index, :show, :approve, :reject, :revert

  def index
    @status = params[:status].to_s
    @status = 'pending' unless SenseiProposal::STATUSES.include?(@status) || @status == 'all'

    # joins(:issue): a proposal whose issue was deleted stays in the audit trail
    # but cannot be listed or acted on, so it is filtered out here.
    scope = @project ? SenseiProposal.for_project(@project) : SenseiProposal.all
    scope = scope.joins(:issue)
    scope = scope.where(:status => @status) unless @status == 'all'
    @proposal_count = scope.count
    @limit = per_page_option
    @proposal_pages = Paginator.new(@proposal_count, @limit, params['page'])
    @offset ||= @proposal_pages.offset

    @proposals = scope.newest_first.includes(:rule, :issue)
                       .limit(@limit).offset(@offset).to_a

    respond_to do |format|
      format.html
      format.json { render :json => @proposals.map { |proposal| proposal_json(proposal) } }
    end
  end

  def show
    @audit_entries = SenseiAuditEntry.where(:proposal_id => @proposal.id).includes(:user).newest_first.to_a

    respond_to do |format|
      format.html
      format.json { render :json => proposal_json(@proposal).merge(:audit => @audit_entries.map { |entry| entry_json(entry) }) }
    end
  end

  def approve
    RedmineSensei::Applier.new(@proposal, :user => User.current, :note => params[:note]).apply!
    respond_to do |format|
      format.html { redirect_to sensei_proposal_path(@proposal), :notice => l(:notice_sensei_applied) }
      format.json { render :json => proposal_json(@proposal.reload), :status => :ok }
    end
  rescue RedmineSensei::Applier::Error => e
    respond_error(e, :approve)
  end

  def reject
    unless @proposal.pending?
      return respond_error(RedmineSensei::Applier::Error.new('only a pending proposal can be rejected'), :reject)
    end
    unless @proposal.issue&.editable?(User.current) || User.current.admin?
      return respond_error(RedmineSensei::Applier::Error.new('issue is not editable'), :reject)
    end

    @proposal.update!(:status => 'rejected', :reviewed_by_id => User.current.id)
    SenseiAuditEntry.record(:rejected, :proposal => @proposal, :user => User.current,
                                       :details => { :note => params[:note].to_s })
    respond_to do |format|
      format.html { redirect_to sensei_proposal_path(@proposal), :notice => l(:notice_sensei_rejected) }
      format.json { render :json => proposal_json(@proposal.reload), :status => :ok }
    end
  end

  def revert
    RedmineSensei::Applier.new(@proposal, :user => User.current).revert!
    respond_to do |format|
      format.html { redirect_to sensei_proposal_path(@proposal), :notice => l(:notice_sensei_reverted) }
      format.json { render :json => proposal_json(@proposal.reload), :status => :ok }
    end
  rescue RedmineSensei::Applier::Error => e
    respond_error(e, :revert)
  end

  private

  def find_project_from_params
    if params[:project_id].present?
      @project = Project.find_by(:id => params[:project_id]) ||
                 Project.find_by(:identifier => params[:project_id].to_s)
      render_404 unless @project
    end
  end

  def find_proposal
    @proposal = SenseiProposal.find_by(:id => params[:id])
    return render_404 if @proposal.nil?

    @project ||= @proposal.project
  end

  # The project list needs the project permission. The cross-project list is
  # admin-only: it shows issues of projects the administrator may not be a
  # member of, and the permission model has no global equivalent.
  #
  # authorize is controller/action based: Redmine maps
  # sensei_proposals#show to view_sensei_proposals through the permission
  # declared in init.rb, so the bare call is the correct check here.
  def authorize_index
    if @project
      authorize
    elsif !User.current.admin?
      deny_access
    end
  end

  def authorize_view
    authorize
  end

  def authorize_review
    authorize
  end

  def respond_error(error, action)
    Rails.logger.info("redmine_sensei: #{action} failed: #{error.class}: #{error.message}")
    respond_to do |format|
      format.html do
        flash[:error] = error.message
        redirect_to sensei_proposal_path(@proposal)
      end
      format.json do
        status = error.is_a?(RedmineSensei::Applier::StaleError) ? :conflict : :unprocessable_entity
        render :json => { :errors => [error.message] }, :status => status
      end
    end
  end

  def proposal_json(proposal)
    {
      :id => proposal.id,
      :issue_id => proposal.issue_id,
      :project_id => proposal.project_id,
      :status => proposal.status,
      :changes => proposal.changes,
      :rationale => proposal.rationale,
      :rule => proposal.rule&.name,
      :created_at => proposal.created_at,
      :applied_on => proposal.applied_on,
      :reverted_on => proposal.reverted_on
    }
  end

  def entry_json(entry)
    {
      :action => entry.action,
      :user_id => entry.user_id,
      :details => entry.details,
      :created_at => entry.created_at
    }
  end
end
