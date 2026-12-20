# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# The client half of MCP: discovering a server's tools and exposing them to
# Sensei's read-only tool loop. HTTP is stubbed here; the real wire format is
# exercised over a socket in mcp_client_integration_test.rb.
class SenseiMcpClientTest < ActiveSupport::TestCase
  def setup
    @previous_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    RedmineSensei::Tools.registry.clear
    @previous_settings = Setting['plugin_redmine_sensei']
    Setting['plugin_redmine_sensei'] = {}
    Setting.clear_cache
    SenseiMcpServer.delete_all
  end

  def teardown
    Rails.cache = @previous_cache
    RedmineSensei::Tools.registry.clear
    SenseiMcpServer.delete_all
    Setting['plugin_redmine_sensei'] = @previous_settings
    Setting.clear_cache
  end

  # The settings form carries an optional JSON list so an installation that
  # cannot reach the admin page can still declare several servers.
  def settings_with_servers(json, enabled: true)
    Setting['plugin_redmine_sensei'] = { 'mcp_client_enabled' => (enabled ? '1' : '0'),
                                         'mcp_client_servers' => json }
    Setting.clear_cache
  end

  def test_servers_from_the_settings_json_are_used
    settings_with_servers('[{"url":"https://one.example.com/mcp","prefix":"one_"},' \
                          '{"url":"https://two.example.com/mcp","prefix":"two_","token":"t2"}]')

    list = RedmineSensei::McpClient.servers
    assert_equal 2, list.size
    assert_equal %w[https://one.example.com/mcp https://two.example.com/mcp], list.map(&:url)
    assert_equal %w[one_ two_], list.map(&:prefix)
    assert_equal 't2', list.last.token
  end

  def test_settings_servers_are_added_to_the_rows_not_replacing_them
    server
    settings_with_servers('[{"url":"https://extra.example.com/mcp","prefix":"extra_"}]')

    list = RedmineSensei::McpClient.servers
    assert_equal 2, list.size
    assert_includes list.map(&:name), 'remote'
    assert_includes list.map(&:url), 'https://extra.example.com/mcp'
  end

  def test_settings_servers_are_ignored_while_the_client_switch_is_off
    settings_with_servers('[{"url":"https://one.example.com/mcp"}]', :enabled => false)

    assert_empty RedmineSensei::McpClient.servers
  end

  def test_invalid_json_is_ignored_rather_than_raising
    settings_with_servers('not json at all {{{')

    assert_empty RedmineSensei::McpClient.servers
  end

  def test_a_bad_entry_does_not_hide_the_others
    settings_with_servers('[{"nothing":true},{"url":"https://ok.example.com/mcp"}]')

    list = RedmineSensei::McpClient.servers
    assert_equal 1, list.size
    assert_equal 'https://ok.example.com/mcp', list.first.url
  end

  def test_disabled_and_incomplete_entries_are_skipped
    settings_with_servers('[{"url":"https://off.example.com/mcp","enabled":false},' \
                          '{"command":""},{"url":"https://kept.example.com/mcp"}]')

    assert_equal ['https://kept.example.com/mcp'], RedmineSensei::McpClient.servers.map(&:url)
  end

  def test_a_stdio_entry_from_settings_carries_its_command_and_arguments
    settings_with_servers('[{"transport":"stdio","command":"ruby","arguments":["a.rb","--flag"]}]')

    config = RedmineSensei::McpClient.servers.first
    assert_equal true, config.stdio?
    assert_equal 'ruby', config.command
    assert_equal %w[a.rb --flag], config.arguments
  end

  def server(attributes = {})
    SenseiMcpServer.create!({ :name => 'remote', :transport => 'http',
                              :url => 'https://mcp.example.com/mcp',
                              :prefix => 'remote_', :cache_minutes => 10, :timeout => 5,
                              :read_only => true, :enabled => true }.merge(attributes))
  end

  def config(attributes = {})
    RedmineSensei::McpClient.from_row(server(attributes))
  end

  def tools_payload
    { 'result' => { 'tools' => [
      { 'name' => 'lookup', 'description' => 'Look something up',
        'inputSchema' => { 'type' => 'object', 'properties' => { 'q' => { 'type' => 'string' } } } }
    ] } }
  end

  def test_servers_come_from_the_table
    server(:name => 'alpha', :prefix => 'alpha_')
    server(:name => 'beta', :prefix => 'beta_')

    assert_equal %w[alpha beta], RedmineSensei::McpClient.servers.map(&:name)
  end

  def test_the_legacy_settings_entry_still_works
    Setting['plugin_redmine_sensei'] = { 'mcp_client_enabled' => '1',
                                        'mcp_client_url' => 'https://legacy.example.com/mcp',
                                        'mcp_client_prefix' => 'old_' }
    Setting.clear_cache

    configs = RedmineSensei::McpClient.servers
    assert_equal 1, configs.size
    assert_equal 'old_', configs.first.prefix
    assert_equal 'https://legacy.example.com/mcp', configs.first.url
  end

  def test_discovered_tools_are_registered_read_only_under_their_prefix
    cfg = config
    RedmineSensei::McpClient.stubs(:http_request).returns(tools_payload)

    assert_equal 1, RedmineSensei::McpClient.register_tools!

    definition = RedmineSensei::Tools.fetch('remote_lookup')
    assert definition.read_only
    assert_equal 'Look something up', definition.description
    assert_equal 'lookup', RedmineSensei::McpClient.remote_name(cfg, 'remote_lookup')
  end

  def test_statements_from_two_servers_do_not_collide
    config(:name => 'a', :prefix => 'a_')
    config(:name => 'b', :prefix => 'b_')
    RedmineSensei::McpClient.stubs(:http_request).returns(tools_payload)

    assert_equal 2, RedmineSensei::McpClient.register_tools!
    assert_includes RedmineSensei::Tools.names, 'a_lookup'
    assert_includes RedmineSensei::Tools.names, 'b_lookup'
  end

  def test_a_tool_call_returns_its_text_content
    cfg = config
    RedmineSensei::McpClient.stubs(:http_request)
                         .with { |_config, method, _params| method == 'tools/list' }
                         .returns(tools_payload)
    RedmineSensei::McpClient.stubs(:http_request)
                         .with { |_config, method, _params| method == 'tools/call' }
                         .returns('result' => { 'content' => [{ 'type' => 'text', 'text' => 'issue 42' }] })

    RedmineSensei::McpClient.register_tools!
    result = RedmineSensei::Tools.execute('remote_lookup', :context => {}, :arguments => { 'q' => '42' })

    assert_equal 'issue 42', result
    assert_equal 'https://mcp.example.com/mcp', cfg.url
  end

  def test_a_dead_server_does_not_break_registration
    config
    RedmineSensei::McpClient.stubs(:http_request).raises(Errno::ECONNREFUSED)

    assert_equal 0, RedmineSensei::McpClient.register_tools!
    assert_empty RedmineSensei::Tools.names
  end

  def test_the_tool_list_is_cached
    cfg = config
    RedmineSensei::McpClient.expects(:http_request).once.returns(tools_payload)

    2.times { RedmineSensei::McpClient.tools(cfg) }
  end

  def test_only_the_servers_whose_tools_are_used_contribute_instructions
    server(:name => 'alpha', :prefix => 'a_', :instructions => 'Be careful.')
    server(:name => 'beta', :prefix => 'b_', :instructions => 'Never write.')

    text = RedmineSensei::McpClient.applicable_instructions(['a_lookup'])

    assert_includes text, 'alpha: Be careful.'
    refute_includes text, 'Never write.'
  end

  def test_no_tools_means_no_instructions
    server(:name => 'alpha', :prefix => 'a_', :instructions => 'Be careful.')

    assert_equal '', RedmineSensei::McpClient.applicable_instructions([])
  end

  def test_a_stdio_server_is_reachable_through_a_spawned_process
    script = File.join(Dir.tmpdir, "sensei_mcp_stdio_#{Process.pid}.rb")
    File.write(script, <<~RUBY_SCRIPT)
      require 'json'
      line = $stdin.gets
      request = JSON.parse(line)
      puts({ 'jsonrpc' => '2.0', 'id' => request['id'],
             'result' => { 'content' => [{ 'type' => 'text', 'text' => 'stdio ok' }] } }.to_json)
    RUBY_SCRIPT
    row = SenseiMcpServer.create!(:name => 'local', :transport => 'stdio', :command => RbConfig.ruby,
                                  :arguments => [script], :prefix => 's_', :cache_minutes => 5,
                                  :timeout => 10, :read_only => true, :enabled => true)
    config = RedmineSensei::McpClient.from_row(row)

    assert_equal 'stdio ok', RedmineSensei::McpClient.call_tool(config, 'anything', {})
  ensure
    File.delete(script) if script && File.exist?(script)
  end

  def test_a_missing_stdio_command_reports_itself
    row = SenseiMcpServer.create!(:name => 'broken', :transport => 'stdio', :command => '/nonexistent/mcp',
                                  :prefix => 'x_', :cache_minutes => 5, :timeout => 5,
                                  :read_only => true, :enabled => true)
    config = RedmineSensei::McpClient.from_row(row)

    error = assert_raises(RedmineSensei::McpClient::Error) do
      RedmineSensei::McpClient.fetch_tools(config)
    end
    assert_includes error.message, 'not found'
  end

  def test_an_error_payload_raises
    cfg = config
    RedmineSensei::McpClient.stubs(:http_request).returns('error' => { 'message' => 'nope' })

    error = assert_raises(RedmineSensei::McpClient::Error) { RedmineSensei::McpClient.fetch_tools(cfg) }
    assert_includes error.message, 'nope'
  end
end
