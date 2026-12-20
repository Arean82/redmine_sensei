# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiMcpSettingsControllerTest < ActionController::TestCase
  tests SenseiMcpSettingsController

  def setup
    @request.session[:user_id] = 1
    @previous = Setting['plugin_redmine_sensei']
    Setting['plugin_redmine_sensei'] = {}
    Setting.clear_cache
  end

  def teardown
    Setting['plugin_redmine_sensei'] = @previous || {}
    Setting.clear_cache
  end

  def store(values)
    Setting['plugin_redmine_sensei'] = values
    Setting.clear_cache
  end

  def test_generate_returns_a_fresh_token_without_saving_it
    post :token

    assert_response :success
    token = JSON.parse(@response.body)['token'].to_s
    assert_equal 48, token.length
    hex = ('0'..'9').to_a.concat(('a'..'f').to_a)
    assert token.each_char.all? { |char| hex.include?(char) }, 'the token must be hex'
    assert_equal '', RedmineSensei.mcp_server_token, 'the button must not write a setting'
  end

  def test_generate_requires_post
    get :token

    assert_response 405
  end

  def test_generate_requires_an_administrator
    @request.session[:user_id] = 3

    post :token

    assert_response 403
  end

  def test_export_is_refused_until_a_token_is_saved
    get :export

    assert_response :redirect
    assert_equal I18n.t(:text_sensei_mcp_export_no_token), flash[:error]
  end

  def test_export_renders_the_saved_settings_as_xml
    store('mcp_enabled' => '1', 'mcp_chat_enabled' => '1',
          'mcp_instructions' => 'Be "nice" & brief',
          'mcp_server_token' => 'tok-123',
          'model' => 'gpt-x', 'max_output_tokens' => '512', 'request_timeout' => '30')

    get :export

    assert_response :success
    assert_includes @response.content_type.to_s, 'application/xml'
    assert_includes @response.headers['Cache-Control'].to_s, 'no-store'
    body = @response.body
    assert_includes body, '<sensei-mcp version="1">'
    assert_includes body, '<enabled>1</enabled>'
    assert_includes body, '<chat-enabled>1</chat-enabled>'
    assert_includes body, '<endpoint>http://test.host/sensei_mcp</endpoint>'
    assert_includes body, '<instructions>Be &quot;nice&quot; &amp; brief</instructions>'
    assert_includes body, '<token>tok-123</token>'
    assert_includes body, '<model>gpt-x</model>'
    assert_includes body, '<max-output-tokens>512</max-output-tokens>'
    assert_includes body, '<request-timeout>30</request-timeout>'
  end

  def test_export_requires_an_administrator
    @request.session[:user_id] = 3
    store('mcp_server_token' => 'tok-123')

    get :export

    assert_response 403
  end
end
