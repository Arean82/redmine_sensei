# frozen_string_literal: true

# Read-only view of what the plugin asked the model and what came back. Without
# it, a failing provider is only visible in the log, which is the wrong place to
# look when a rule is not producing proposals.
class SenseiRunsController < ApplicationController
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
  end
end
