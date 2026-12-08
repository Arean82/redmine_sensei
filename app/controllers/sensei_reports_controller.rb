# frozen_string_literal: true

# Project health and work report: the project's own numbers, summarised by the
# model when a provider is configured and by a deterministic sentence when it is
# not. Read-only — it never proposes and never writes.
class SenseiReportsController < ApplicationController
  accept_api_auth :show

  before_action :find_project_by_project_id
  # Redmine's own guard, which resolves through the view_sensei_reports
  # permission declared in init.rb. Without that declaration every request was
  # refused, administrators included.
  before_action :authorize
  before_action :require_ai_first

  def show
    @report = RedmineSensei::ReportService.new(@project, :days => days,
                                                         :user => User.current).generate

    respond_to do |format|
      format.html
      format.json { render :json => @report }
    end
  end

  private

  def days
    requested = params[:days].to_s.strip
    return 7 if requested.empty?

    value = requested.to_i
    value.zero? ? 7 : value.clamp(1, 90)
  end

  # A report is an AI-first surface, like the Ask panel: in Default mode the route
  # exists but refuses, so a bookmark cannot reach it.
  def require_ai_first
    return if performed?
    return if RedmineSensei.ai_first?

    render_403
  end
end
