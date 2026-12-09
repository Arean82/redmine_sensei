# frozen_string_literal: true

# Read-only view of what the plugin asked the model and what came back. Without
# it, a failing provider is only visible in the log, which is the wrong place to
# look when a rule is not producing proposals.
class SenseiRunsController < ApplicationController
  accept_api_auth :index

  layout 'admin'

  # The view renders field labels, which live in the proposals helper.
  helper :sensei_proposals

  before_action :require_admin

  def index
    @status = params[:status].to_s
    @status = 'all' unless SenseiRun::STATUSES.include?(@status) || @status == 'all'
    @rule = SenseiRule.find_by(:id => params[:rule_id]) if params[:rule_id].present?

    scope = SenseiRun.newest_first.includes(:rule, :issue)
    scope = scope.where(:status => @status) unless @status == 'all'
    scope = scope.where(:rule_id => @rule.id) if @rule

    @run_count = scope.count
    @limit = per_page_option
    @run_pages = Paginator.new(@run_count, @limit, params['page'])
    @offset ||= @run_pages.offset
    @runs = scope.limit(@limit).offset(@offset).to_a

    # Assistant usage for today, per person: chat spend follows people, so it does
    # not belong in the per-rule budget.
    @usage = SenseiUsage.where(:day => Date.current).includes(:user).order(:user_id).to_a

    respond_to do |format|
      format.html
      format.json { render :json => @runs.map { |run| run_json(run) } }
    end
  end

  private

  def run_json(run)
    {
      :id => run.id,
      :rule_id => run.rule_id,
      :rule => run.rule&.name,
      :issue_id => run.issue_id,
      :status => run.status,
      :model => run.model,
      :prompt_tokens => run.prompt_tokens,
      :completion_tokens => run.completion_tokens,
      :latency_ms => run.latency_ms,
      :error_message => run.error_message,
      :created_at => run.created_at
    }
  end
end
