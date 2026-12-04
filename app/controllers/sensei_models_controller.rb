# frozen_string_literal: true

# Refreshes the cached model list for the configured provider. A GET because the
# only thing it changes is a cache entry, and it is reachable by a plain link
# from the settings page (no JavaScript in the plugin).
class SenseiModelsController < ApplicationController
  before_action :require_admin

  # A JSON request is treated by Redmine as an API call and ignores the session,
  # so an administrator using a script authenticates with the API key.
  accept_api_auth :index

  def index
    result = RedmineSensei::ModelCatalog.refresh

    respond_to do |format|
      format.html do
        if result.ok?
          flash[:notice] = l(:notice_sensei_models_found, :count => result.models.size)
        else
          flash[:error] = l(:error_sensei_models, :message => result.error)
        end
        redirect_to plugin_settings_path('redmine_sensei')
      end
      format.json do
        if result.ok?
          render :json => { :models => result.models }
        else
          render :json => { :error => result.error },
                 :status => result_status(result.error)
        end
      end
    end
  end

  private

  # A missing endpoint is the administrator's to fix (422); anything else is the
  # provider failing (502), which is not the request's fault.
  def result_status(message)
    message.to_s.start_with?('Sensei ') ? :unprocessable_entity : :bad_gateway
  end
end
