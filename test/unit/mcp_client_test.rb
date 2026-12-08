# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# The client half of MCP: discovering a remote server's tools and exposing them
# to Sensei's read-only tool loop. No real HTTP: post is stubbed, so these tests
# pin the protocol handling, the namespacing and the failure behaviour.
class SenseiMcpClientTest < ActiveSupport::TestCase
  def setup
    @previous_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    RedmineSensei::Tools.registry.clear
    @previous_settings = Setting['plugin_redmine_sensei']
    Setting['plugin_redmine_sensei'] = {
      'mcp_client_enabled' => '1',
      'mcp_client_url' => 'https://mcp.example.com/mcp',
      'mcp_client_timeout' => '5'
    }
    Setting.clear_cache
  end

  def teardown
    Rails.cache = @previous_cache
    RedmineSensei::Tools.registry.clear
    Setting['plugin_redmine_sensei'] = @previous_settings
    Setting.clear_cache
  end

  def ok(body)
    response = Net::HTTPOK.new('1.1', '200', 'OK')
    response.instance_variable_set(:@body, body)
    response.instance_variable_set(:@read, true)
    response
  end

  def tools_reply
    {
      'jsonrpc' => '2.0', 'id' => 1,
      'result' => { 'tools' => [
        { 'name' => 'lookup', 'description' => 'Look something up',
          'inputSchema' => { 'type' => 'object', 'properties' => { 'q' => { 'type' => 'string' } } } }
      ] }
    }.to_json
  end

  def test_nothing_is_fetched_when_the_client_is_disabled
    Setting['plugin_redmine_sensei'] = { 'mcp_client_enabled' => '0' }
    Setting.clear_cache

    refute RedmineSensei::McpClient.enabled?
    RedmineSensei::McpClient.expects(:post).never
    assert_equal [], RedmineSensei::McpClient.tools
  end

  def test_discovered_tools_are_registered_read_only_under_a_namespace
    RedmineSensei::McpClient.stubs(:post).returns(ok(tools_reply))

    assert_equal 1, RedmineSensei::McpClient.register_tools!

    definition = RedmineSensei::Tools.fetch('mcp__lookup')
    assert definition.read_only
    assert_equal 'Look something up', definition.description
    assert_includes RedmineSensei::Tools.names, 'mcp__lookup'
  end

  def test_a_tool_call_is_forwarded_and_its_text_content_returned
    RedmineSensei::McpClient.stubs(:post)
                         .with(anything, includes('"tools/list"'), anything)
                         .returns(ok(tools_reply))
    RedmineSensei::McpClient.stubs(:post)
                         .with(anything, includes('"tools/call"'), anything)
                         .returns(ok({ 'jsonrpc' => '2.0', 'id' => 1,
                                       'result' => { 'content' => [{ 'type' => 'text',
                                                                     'text' => 'issue 42' }] } }.to_json))

    RedmineSensei::McpClient.register_tools!
    result = RedmineSensei::Tools.execute('mcp__lookup', :context => {}, :arguments => { 'q' => '42' })

    assert_equal 'issue 42', result
  end

  def test_an_sse_response_is_understood
    sse = "event: message\ndata: #{tools_reply}\n\n"
    RedmineSensei::McpClient.stubs(:post).returns(ok(sse))

    assert_equal 'lookup', RedmineSensei::McpClient.fetch_tools.first['name']
  end

  def test_an_error_payload_raises
    RedmineSensei::McpClient.stubs(:post).returns(
      ok({ 'jsonrpc' => '2.0', 'id' => 1, 'error' => { 'message' => 'nope' } }.to_json)
    )

    error = assert_raises(RedmineSensei::McpClient::Error) { RedmineSensei::McpClient.fetch_tools }
    assert_includes error.message, 'nope'
  end

  def test_a_dead_server_does_not_break_registration
    RedmineSensei::McpClient.stubs(:post).raises(Errno::ECONNREFUSED)

    assert_equal 0, RedmineSensei::McpClient.register_tools!
    assert_empty RedmineSensei::Tools.names
  end

  def test_the_prefix_and_cache_lifetime_come_from_the_settings
    Setting['plugin_redmine_sensei'] = { 'mcp_client_enabled' => '1',
                                        'mcp_client_url' => 'https://mcp.example.com/mcp',
                                        'mcp_client_prefix' => 'remote_',
                                        'mcp_client_cache_minutes' => '3' }
    Setting.clear_cache
    RedmineSensei::McpClient.stubs(:post).returns(ok(tools_reply))

    RedmineSensei::McpClient.register_tools!

    assert_includes RedmineSensei::Tools.names, 'remote_lookup'
    assert_equal 'lookup', RedmineSensei::McpClient.remote_name('remote_lookup')
    assert_equal 3, RedmineSensei::McpClient.cache_minutes
  end

  def test_tools_are_cached_between_calls
    RedmineSensei::McpClient.expects(:post).once.returns(ok(tools_reply))

    2.times { RedmineSensei::McpClient.tools }
  end
end
