# frozen_string_literal: true

# The server-mode MCP settings that cannot live inside Redmine's settings form:
# the token generator and the XML download. Both are administrator-only, and
# neither writes a setting: the settings form carries the token as
# settings[mcp_server_token] and its own Apply stores it.
class SenseiMcpSettingsController < ApplicationController
  before_action :require_admin

  # Answers the *Auto-generate MCP settings* button with a fresh token. The
  # form fills its token field with it and ticks the endpoint switches; the
  # administrator still clicks Apply, so the button never changes a setting
  # behind the form's back.
  def token
    return head(:method_not_allowed, 'Allow' => 'POST') unless request.post?

    render :json => { :token => RedmineSensei.generate_mcp_server_token }
  end

  # Sends the saved settings as an XML file. The token inside is the credential;
  # without one there is nothing for another plugin to authenticate with.
  def export
    if RedmineSensei.mcp_server_token.blank?
      flash[:error] = l(:text_sensei_mcp_export_no_token)
      redirect_to plugin_settings_path(:id => 'redmine_sensei', :tab => 'mcp')
      return
    end

    xml = RedmineSensei::McpSettingsXml.render(
      :endpoint => "#{request.base_url}#{sensei_mcp_path}",
      :settings => RedmineSensei.settings
    )
    # The file carries the token, so no shared cache may keep a copy.
    response.headers['Cache-Control'] = 'no-store'
    send_data xml, :filename => 'sensei_mcp_settings.xml',
                   :type => 'application/xml; charset=utf-8'
  end
end
