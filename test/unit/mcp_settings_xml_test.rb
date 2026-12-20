# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiMcpSettingsXmlTest < ActiveSupport::TestCase
  def test_render_escapes_values
    xml = RedmineSensei::McpSettingsXml.render(
      :endpoint => 'http://host/sensei_mcp?a=1&b=2',
      :settings => { 'mcp_enabled' => '1', 'mcp_chat_enabled' => '0',
                     'mcp_instructions' => '<script>' }
    )

    assert_includes xml, '<endpoint>http://host/sensei_mcp?a=1&amp;b=2</endpoint>'
    assert_includes xml, '<instructions>&lt;script&gt;</instructions>'
    assert_includes xml, '<enabled>1</enabled>'
    assert_includes xml, '<chat-enabled>0</chat-enabled>'
  end

  def test_generated_token_matches_only_itself
    token = RedmineSensei.generate_mcp_server_token
    settings = { 'mcp_server_token' => token }

    assert RedmineSensei.mcp_server_token?(token, settings)
    refute RedmineSensei.mcp_server_token?('not-the-token', settings)
    refute RedmineSensei.mcp_server_token?(token, { 'mcp_server_token' => '' })
    refute RedmineSensei.mcp_server_token?('', settings)
  end

  def test_an_encrypted_stored_token_is_matched_in_clear_text
    settings = { 'mcp_server_token' => RedmineSensei.encrypt_api_key('secret-token') }

    assert RedmineSensei.mcp_server_token?('secret-token', settings)
    refute RedmineSensei.mcp_server_token?('wrong', settings)
  end
end
