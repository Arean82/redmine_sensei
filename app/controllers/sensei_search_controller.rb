# frozen_string_literal: true

# Ask-style search over the retrieval index, scoped to one project and filtered by
# what the current user may see. Read-only: it never proposes and never writes.
class SenseiSearchController < ApplicationController
  # A JSON caller authenticates with a Redmine API key, the same way every other
  # read endpoint in the plugin does.
  accept_api_auth :index

  before_action :find_project_by_project_id
  before_action :authorize_view
  before_action :require_ai_first

  def index
    @query = params[:q].to_s.strip
    @hits = if @query.empty? || !RedmineSensei::Retriever.new.available?
              []
            else
              RedmineSensei::Retriever.new.search(@query, :identity => User.current,
                                                          :project => @project, :limit => limit)
            end

    respond_to do |format|
      format.html
      format.json do
        render :json => {
          :query => @query,
          :results => @hits.map do |hit|
            { :kind => hit.kind, :record_id => hit.record_id, :issue_id => hit.issue_id,
              :title => hit.title, :snippet => hit.snippet, :score => hit.score }
          end
        }
      end
    end
  end

  private

  def limit
    value = params[:limit].to_i
    return 10 if value <= 0

    [value, 50].min
  end

  def authorize_view
    render_403 unless User.current.allowed_to?(:view_sensei_proposals, @project)
  end

  # Retrieval is an AI-first capability, like the Ask panel. In Default the route
  # exists but refuses, so a bookmark cannot reach an index the mode does not
  # expose.
  def require_ai_first
    return if RedmineSensei.ai_first?

    render_403
  end
end
