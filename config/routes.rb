# frozen_string_literal: true

# Plugin routes. Every route is mounted under the plugin's own path space so it
# cannot shadow a Redmine route.
get 'projects/:project_id/sensei_proposals', :to => 'sensei_proposals#index', :as => 'project_sensei_proposals'
get 'projects/:project_id/sensei_report', :to => 'sensei_reports#show', :as => 'project_sensei_report'
post 'sensei_completions', :to => 'sensei_completions#create', :as => 'sensei_completions'

resources :sensei_proposals, :only => [:index, :show] do
  collection do
    post :bulk
  end
  member do
    post :approve
    post :reject
    post :revert
  end
end

get 'projects/:project_id/sensei_search', :to => 'sensei_search#index', :as => 'project_sensei_search'

get   'projects/:project_id/sensei_budget', :to => 'sensei_project_budgets#show', :as => 'project_sensei_budget'
patch 'projects/:project_id/sensei_budget', :to => 'sensei_project_budgets#update'

get  'projects/:project_id/sensei_chat', :to => 'sensei_chat#show', :as => 'project_sensei_chat'
post 'projects/:project_id/sensei_chat', :to => 'sensei_chat#create'
# Server-sent events. A separate path, so the JSON and HTML contracts of the
# action above never change shape because of a query parameter.
post 'projects/:project_id/sensei_chat/stream', :to => 'sensei_chat#stream', :as => 'project_sensei_chat_stream'

post 'projects/:project_id/sensei/analyze/:issue_id', :to => 'sensei_analysis#create', :as => 'sensei_analyze_issue'

resources :sensei_rules
resources :sensei_skills do
  collection do
    # Code skills have no database id, so invocation is addressed by key.
    post 'invoke/:skill_key', :action => :invoke, :as => :invoke
    # Same reason: which projects may use a skill is addressed by key.
    get   'projects/:skill_key', :action => :projects, :as => :projects
    patch 'projects/:skill_key', :action => :update_projects
  end
end
resources :sensei_runs, :only => [:index]

resources :sensei_mcp_servers, :except => [:show] do
  collection do
    post 'import', :action => :import, :as => :import
    post 'bulk', :action => :bulk_create, :as => :bulk
  end
  member do
    get 'test', :action => :test, :as => :test
  end
end

get 'sensei_models', :to => 'sensei_models#index', :as => 'sensei_models'

post 'sensei_mcp', :to => 'sensei_mcp#handle', :as => 'sensei_mcp'
post 'sensei_mcp/register', :to => 'sensei_mcp#register', :as => 'sensei_mcp_register'
post 'sensei_mcp/token', :to => 'sensei_mcp#token', :as => 'sensei_mcp_token'

post 'sensei_mcp_settings/token', :to => 'sensei_mcp_settings#token', :as => 'sensei_mcp_settings_token'
get 'sensei_mcp_settings/export', :to => 'sensei_mcp_settings#export', :as => 'sensei_mcp_settings_export'

post 'sensei_maintenance/prune', :to => 'sensei_maintenance#prune', :as => 'sensei_prune'
post 'sensei_maintenance/triage', :to => 'sensei_maintenance#triage', :as => 'sensei_sweep'
