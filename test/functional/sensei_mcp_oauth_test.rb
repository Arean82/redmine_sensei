# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# Dynamic client registration plus the client-credentials grant, and the bearer
# token being accepted by the JSON-RPC endpoint in place of an API key.
class SenseiMcpOauthTest < ActionController::TestCase
  tests SenseiMcpController

  def setup
    Setting['plugin_redmine_sensei'] = { 'mcp_enabled' => '1' }
    Setting.clear_cache
    SenseiMcpClient.delete_all
    SenseiMcpAccessToken.delete_all
    @request.session[:user_id] = nil
  end

  def teardown
    SenseiMcpClient.delete_all
    SenseiMcpAccessToken.delete_all
    Setting['plugin_redmine_sensei'] = {}
    Setting.clear_cache
  end

  def register_client
    @request.env['RAW_POST_DATA'] = { :client_name => 'probe' }.to_json
    post :register
    assert_response :created
    JSON.parse(@response.body)
  end

  def test_registration_returns_a_client_id_and_a_secret_once
    body = register_client

    assert body['client_id'].to_s.length > 10
    assert body['client_secret'].to_s.length > 10
    assert_equal ['client_credentials'], body['grant_types']

    client = SenseiMcpClient.find_by(:client_id => body['client_id'])
    refute_includes client.secret_hash.to_s, body['client_secret']
  end

  def test_the_token_endpoint_issues_a_bearer_token
    registration = register_client

    post :token, :params => { :grant_type => 'client_credentials',
                              :client_id => registration['client_id'],
                              :client_secret => registration['client_secret'] }

    assert_response :success
    body = JSON.parse(@response.body)
    assert_equal 'Bearer', body['token_type']
    assert body['access_token'].to_s.length > 10
    assert_equal 3600, body['expires_in']
  end

  def test_a_wrong_secret_is_refused
    registration = register_client

    post :token, :params => { :grant_type => 'client_credentials',
                              :client_id => registration['client_id'],
                              :client_secret => 'wrong' }

    assert_response :unauthorized
    assert_equal 'invalid_client', JSON.parse(@response.body)['error']
  end

  def test_a_bearer_token_is_accepted_by_the_jsonrpc_endpoint
    registration = register_client
    post :token, :params => { :grant_type => 'client_credentials',
                              :client_id => registration['client_id'],
                              :client_secret => registration['client_secret'] }
    token = JSON.parse(@response.body)['access_token']

    @request.env['HTTP_AUTHORIZATION'] = "Bearer #{token}"
    post :handle, :params => { :jsonrpc => '2.0', :id => 1, :method => 'ping' }, :as => :json

    assert_response :success
    assert_equal({}, JSON.parse(@response.body)['result'])
  end

  def test_an_unknown_bearer_token_is_refused
    @request.env['HTTP_AUTHORIZATION'] = 'Bearer nonsense'
    post :handle, :params => { :jsonrpc => '2.0', :id => 1, :method => 'ping' }, :as => :json

    assert_response :unauthorized
  end
end
