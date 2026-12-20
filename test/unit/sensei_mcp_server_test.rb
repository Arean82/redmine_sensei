# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiMcpServerTest < ActiveSupport::TestCase
  def setup
    SenseiMcpServer.delete_all
  end

  def teardown
    SenseiMcpServer.delete_all
  end

  def build(attributes = {})
    SenseiMcpServer.new({ :name => 'ok', :transport => 'http', :url => 'https://e/mcp',
                          :prefix => 'mcp__', :cache_minutes => 10, :timeout => 5,
                          :read_only => true, :enabled => true }.merge(attributes))
  end

  def test_a_http_server_needs_a_url
    server = build(:url => '')

    refute server.valid?
    assert server.errors[:url].any?
  end

  def test_a_stdio_server_needs_a_command
    server = build(:transport => 'stdio', :url => nil, :command => '')

    refute server.valid?
    assert server.errors[:command].any?
  end

  def test_a_stdio_server_needs_no_url
    assert build(:transport => 'stdio', :url => nil, :command => '/bin/true').valid?
  end

  def test_an_unknown_transport_is_refused
    refute build(:transport => 'carrier-pigeon').valid?
  end

  def test_the_name_is_unique
    build.save!
    refute build.valid?
  end

  # Two servers sharing a prefix register the same tool names and the registry
  # keeps the last one, so the first server's tools would vanish.
  def test_the_prefix_is_unique
    build.save!
    duplicate = build(:name => 'second')

    refute duplicate.valid?
    assert duplicate.errors[:prefix].any?
  end

  def test_a_server_keeps_its_own_prefix
    server = build
    server.save!

    assert server.reload.valid?
  end

  def test_the_name_must_survive_being_part_of_a_tool_name
    refute build(:name => 'has space').valid?
    assert build(:name => 'has-dash_ok').valid?
  end

  def test_the_token_is_encrypted_at_rest
    server = build
    server.token_plain = 'shh'
    server.save!

    refute_includes server[:token].to_s, 'shh'
    assert_equal 'shh', server.reload.token_plain
  end

  def test_arguments_round_trip_as_a_list
    server = build(:transport => 'stdio', :url => nil, :command => '/bin/true')
    server.arguments = ['--port', '8080']
    server.save!

    assert_equal ['--port', '8080'], server.reload.arguments
  end
end
