# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiToolLoopTest < ActiveSupport::TestCase
  # Answers with the queued replies in order, so a multi-turn conversation can be
  # scripted without a provider.
  class ScriptedClient
    attr_reader :calls, :tool_payloads

    def initialize(replies)
      @replies = replies
      @calls = []
      @tool_payloads = []
    end

    def chat(messages, model: nil, fallback_model: nil, schema: nil, tools: nil)
      @calls << messages.map { |m| m.respond_to?(:dup) ? m.dup : m }
      @tool_payloads << tools
      content, calls = @replies.shift || [nil, []]
      RedmineSensei::LlmClient::Response.new(:content => content, :model => 'scripted',
                                             :prompt_tokens => 1, :completion_tokens => 1,
                                             :latency_ms => 1, :tool_calls => calls)
    end
  end

  def setup
    RedmineSensei.reset_skills!
    RedmineSensei::BuiltinTools.register_all!
    @context = RedmineSensei::ToolContext.new(:issue => Issue.find(1),
                                              :identity => User.find(1), :rule => nil, :run => nil)
    @messages = [{ :role => 'system', :content => 'sys' }, { :role => 'user', :content => 'go' }]
  end

  def teardown
    RedmineSensei.reset_skills!
    RedmineSensei::BuiltinTools.register_all!
  end

  def tool_call(name, arguments, id)
    { 'id' => id, 'type' => 'function',
      'function' => { 'name' => name, 'arguments' => arguments.to_json } }
  end

  def test_a_reply_without_tool_calls_finishes_immediately
    client = ScriptedClient.new([['{"changes":{}}', []]])
    result = RedmineSensei::ToolLoop.new(client, @messages, :tool_names => %w[read_issue],
                                         :context => @context).call

    assert_equal 1, result.turns
    assert_empty result.invocations
    assert_includes result.content, 'changes'
  end

  def test_one_tool_call_is_executed_and_its_result_sent_back
    client = ScriptedClient.new([
      [nil, [tool_call('read_issue', { 'id' => 1 }, 'call_1')]],
      ['done', []]
    ])

    result = RedmineSensei::ToolLoop.new(client, @messages, :tool_names => %w[read_issue],
                                         :context => @context).call

    assert_equal 2, result.turns
    assert_equal 1, result.invocations.length
    assert_equal 'read_issue', result.invocations.first.name
    assert result.invocations.first.result_bytes.positive?
    assert_nil result.invocations.first.error

    second = client.calls.last
    tool_message = second.find { |m| m[:role] == 'tool' }
    assert tool_message, 'the loop must send the result back'
    assert_equal 'call_1', tool_message[:tool_call_id]
  end

  def test_tools_are_offered_to_the_provider
    client = ScriptedClient.new([['ok', []]])
    RedmineSensei::ToolLoop.new(client, @messages, :tool_names => %w[search_issues],
                                :context => @context).call

    offered = client.tool_payloads.first
    assert_equal 1, offered.length
    assert_equal 'search_issues', offered.first['function']['name']
  end

  def test_the_call_cap_stops_the_loop
    calls = (1..5).map { |i| [nil, [tool_call('read_issue', { 'id' => 1 }, "call_#{i}")]] }
    client = ScriptedClient.new(calls)

    result = RedmineSensei::ToolLoop.new(client, @messages, :tool_names => %w[read_issue],
                                         :context => @context, :max_calls => 2).call

    assert_equal 2, result.invocations.length
  end

  def test_a_failing_tool_is_reported_to_the_model_not_raised
    client = ScriptedClient.new([
      [nil, [tool_call('missing_tool', {}, 'call_1')]],
      ['recovered', []]
    ])

    result = RedmineSensei::ToolLoop.new(client, @messages, :tool_names => %w[read_issue],
                                         :context => @context).call

    assert_includes result.invocations.first.error, 'UnknownTool'
    assert_equal 'recovered', result.content
  end

  def test_malformed_arguments_do_not_crash_the_loop
    call = { 'id' => 'c1', 'function' => { 'name' => 'search_issues', 'arguments' => 'not json' } }
    client = ScriptedClient.new([[nil, [call]], ['done', []]])

    result = RedmineSensei::ToolLoop.new(client, @messages, :tool_names => %w[search_issues],
                                         :context => @context).call

    assert_equal 1, result.invocations.length
    assert_equal({}, result.invocations.first.arguments)
    assert_nil result.invocations.first.error
  end
end
