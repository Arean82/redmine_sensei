# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)
require 'socket'

# Proves the HTTP wire format against a real socket instead of a stub: a minimal
# server answers one JSON-RPC request per connection, so the request line, the
# bearer header and the JSON parsing are all exercised for real.
class SenseiMcpClientIntegrationTest < ActiveSupport::TestCase
  def setup
    @previous_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    RedmineSensei::Tools.registry.clear
    SenseiMcpServer.delete_all
    @server = TCPServer.new('127.0.0.1', 0)
    @port = @server.addr[1]
    @requests = []
    @responder = lambda { |_payload| {} }
    @thread = Thread.new { serve }
  end

  def teardown
    @thread.kill if @thread.alive?
    @server.close if @server && !@server.closed?
    RedmineSensei::Tools.registry.clear
    SenseiMcpServer.delete_all
    Rails.cache = @previous_cache
  end

  def serve
    loop do
      socket = @server.accept
      handle(socket)
    end
  rescue IOError, Errno::EBADF
    nil
  end

  def handle(socket)
    request_line = socket.gets.to_s
    headers = {}
    while (line = socket.gets) && line.strip != ''
      name, value = line.split(': ', 2)
      headers[name.to_s.downcase] = value.to_s.strip
    end
    length = headers['content-length'].to_i
    body = length.positive? ? socket.read(length) : ''
    payload = JSON.parse(body) rescue {}
    @requests << { :line => request_line, :headers => headers, :payload => payload }
    answer = @responder.call(payload)
    write(socket, answer)
  ensure
    socket.close rescue nil
  end

  def write(socket, payload)
    body = payload.to_json
    socket.write("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n" \
                 "Content-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
    socket.flush
  end

  def config
    row = SenseiMcpServer.create!(:name => 'live', :transport => 'http',
                                  :url => "http://127.0.0.1:#{@port}/mcp",
                                  :prefix => 'live_', :cache_minutes => 5, :timeout => 5,
                                  :read_only => true, :enabled => true)
    row.token_plain = 'shh'
    row.save!
    RedmineSensei::McpClient.from_row(row.reload)
  end

  def test_tool_discovery_round_trips_over_a_socket
    @responder = lambda do |payload|
      { 'jsonrpc' => '2.0', 'id' => payload['id'],
        'result' => { 'tools' => [{ 'name' => 'ping', 'description' => 'Ping' }] } }
    end

    tools = RedmineSensei::McpClient.tools(config)

    assert_equal ['ping'], tools.map { |tool| tool['name'] }
    request = @requests.first
    assert_includes request[:line], 'POST /mcp'
    assert_equal 'Bearer shh', request[:headers]['authorization']
    assert_equal 'tools/list', request[:payload]['method']
  end

  def test_a_tool_call_round_trips_over_a_socket
    @responder = lambda do |payload|
      if payload['method'] == 'tools/list'
        { 'jsonrpc' => '2.0', 'id' => 1, 'result' => { 'tools' => [{ 'name' => 'ping' }] } }
      else
        { 'jsonrpc' => '2.0', 'id' => 1,
          'result' => { 'content' => [{ 'type' => 'text', 'text' => 'pong' }] } }
      end
    end

    config # creates the server row the registry reads
    RedmineSensei::McpClient.register_tools!
    result = RedmineSensei::Tools.execute('live_ping', :context => {}, :arguments => {})

    assert_equal 'pong', result
    call = @requests.find { |request| request[:payload]['method'] == 'tools/call' }
    assert_equal 'ping', call[:payload]['params']['name']
  end

  def test_an_sse_reply_is_accepted
    @responder = lambda do |payload|
      { 'jsonrpc' => '2.0', 'id' => payload['id'],
        'result' => { 'tools' => [{ 'name' => 'sse_tool' }] } }
    end
    # Fixed SSE body: the client must read the data line, not the JSON object.
    original = method(:write)
    define_singleton_method(:write) do |socket, payload|
      body = "event: message\ndata: #{payload.to_json}\n\n"
      socket.write("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n" \
                   "Content-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
      socket.flush
    end

    tools = RedmineSensei::McpClient.tools(config)
    assert_equal ['sse_tool'], tools.map { |tool| tool['name'] }
  ensure
    define_singleton_method(:write, original)
  end
end
