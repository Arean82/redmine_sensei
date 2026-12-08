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

  accept_api_auth :index, :show, :approve, :reject, :revert, :bulk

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

    # A pending queue is ordered by confidence so the most doubtful proposal is
    # reviewed first; applied, rejected and reverted lists stay newest-first.
    ordered = @status == 'pending' ? scope.order(:min_confidence => :asc, :created_at => :desc) : scope.newest_first
    @proposals = ordered.includes(:rule, :issue).limit(@limit).offset(@offset).to_a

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
    # Rejecting writes nothing to the issue, so it needs the review permission
    # only: an issue that has since become read-only must still be rejectable,
    # otherwise its proposal stays pending forever.
    begin
      reject_proposal!(@proposal, params[:note], params[:reason])
    rescue RedmineSensei::Applier::Error => e
      return respond_error(e, :reject)
    end

    respond_to do |format|
      format.html { redirect_to sensei_proposal_path(@proposal), :notice => l(:notice_sensei_rejected) }
      format.json { render :json => proposal_json(@proposal.reload), :status => :ok }
    end
  end

  # Bulk approve or reject. Each proposal is authorised and applied on its own,
  # so one stale or forbidden item does not stop the rest; the flash reports what
  # happened. This is the only path that needs more than one write, so failures
  # are collected instead of raised.
  def bulk
    ids = Array(params[:ids]).map(&:to_i).uniq.reject(&:zero?)
    operation = params[:operation].to_s
    unless %w[approve reject revert].include?(operation)
      return respond_bulk(operation, [], [[nil, l(:error_sensei_unknown_operation)]])
    end
    if ids.empty?
      return respond_bulk(operation, [], [[nil, l(:error_sensei_nothing_selected)]])
    end

    done = []
    failures = []

    SenseiProposal.where(:id => ids).includes(:issue, :project).find_each do |proposal|
      if !User.current.allowed_to?(:review_sensei_proposals, proposal.project)
        failures << [proposal.id, l(:error_sensei_not_allowed)]
        next
      end

      begin
        case operation
        when 'approve'
          RedmineSensei::Applier.new(proposal, :user => User.current).apply!
        when 'reject'
          reject_proposal!(proposal, params[:note], params[:reason])
        when 'revert'
          RedmineSensei::Applier.new(proposal, :user => User.current).revert!
        end
        done << proposal.id
      rescue RedmineSensei::Applier::Error, ActiveRecord::RecordInvalid => e
        failures << [proposal.id, e.message]
      end
    end

    respond_bulk(operation, done, failures)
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

  def reject_proposal!(proposal, note, reason)
    unless proposal.pending?
      raise RedmineSensei::Applier::Error, l(:error_sensei_reject_not_pending)
    end

    reason = reason.presence if reason.present?
    if reason && !SenseiProposal::REJECTION_REASONS.include?(reason)
      raise RedmineSensei::Applier::Error, l(:error_sensei_unknown_reason, :reason => reason)
    end

    proposal.update!(:status => 'rejected', :reviewed_by_id => User.current.id,
                     :rejection_reason => reason)
    SenseiAuditEntry.record(:rejected, :proposal => proposal, :user => User.current,
                                       :details => { :note => note.to_s, :reason => reason.to_s })
  end

  def respond_bulk(operation, done, failures)
    summary = l(:"notice_sensei_bulk_#{operation}", :count => done.size, :failed => failures.size)

    respond_to do |format|
      format.html do
        flash[:notice] = summary
        failures.each { |id, message| flash[:warning] = [flash[:warning], id ? "##{id}: #{message}" : message].compact.join(' | ') }
        redirect_back_or_default(@project ? project_sensei_proposals_path(@project) : sensei_proposals_path)
      end
      format.json do
        render :json => { :operation => operation, :done => done,
                          :failed => failures.map { |id, message| { :id => id, :error => message } } },
               :status => failures.any? && done.empty? ? :unprocessable_entity : :ok
      end
    end
  end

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
        status =
          if error.is_a?(RedmineSensei::Applier::StaleError)
            :conflict
          elsif error.is_a?(RedmineSensei::Applier::DryRunError)
            :forbidden
          else
            :unprocessable_entity
          end
        render :json => { :errors => [error.message] }, :status => status
      end
    end
  end

  def proposal_json(proposal)
    {
      :id => proposal.id,
      :issue_id => proposal.issue_id,
      :project_id => proposal.project_id,
      :target_type => proposal.target_type,
      :status => proposal.status,
      :changes => proposal.changes,
      :rationale => proposal.rationale,
      :confidence => proposal.confidence,
      :min_confidence => proposal.min_confidence,
      :rejection_reason => proposal.rejection_reason,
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
