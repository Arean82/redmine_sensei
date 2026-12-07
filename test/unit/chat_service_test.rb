# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiChatServiceTest < ActiveSupport::TestCase
  class FakeClient
    attr_reader :calls

    def initialize(content)
      @content = content
      @calls = []
    end

    def configured?
      true
    end

    def chat(messages, model: nil, fallback_model: nil, schema: nil, tools: nil)
      @calls << messages
      RedmineSensei::LlmClient::Response.new(:content => @content, :model => 'fake',
                                             :prompt_tokens => 1, :completion_tokens => 1,
                                             :latency_ms => 1)
    end

    def embed(text, model:)
      lowered = text.to_s.downcase
      %w[recipe print broken].map { |word| lowered.include?(word) ? 1.0 : 0.0 } + [0.1]
    end

    # Streams the stored content in three arbitrary pieces, so the caller sees the
    # same bytes split as a provider would send them.
    def chat_stream(messages, model: nil, tools: nil)
      @calls << messages
      pieces = [@content[0, 7], @content[7, 9], @content[16..].to_s]
      pieces.each { |piece| yield piece unless piece.empty? }
      RedmineSensei::LlmClient::Response.new(:content => @content, :model => 'fake',
                                             :prompt_tokens => nil, :completion_tokens => nil,
                                             :latency_ms => nil)
    end
  end

  def setup
    @project = Project.find(1)
    @user = User.find(1)
    @chat = SenseiChat.for(@project, @user)
    @chat.messages.delete_all
    SenseiIndexEntry.delete_all
    SenseiProposal.delete_all
    SenseiIndexEntry.create!(:kind => 'issue', :record_id => 1, :issue_id => 1,
                             :project_id => @project.id, :title => 'Cannot print recipe',
                             :snippet => 'printing broken', :model => 'embed-test',
                             :values => [1.0, 1.0, 1.0, 0.1])
    @previous_settings = Setting['plugin_redmine_sensei']
    Setting['plugin_redmine_sensei'] = { 'endpoint' => 'https://api.example.com/v1',
                                         'api_key' => 'k', 'embedding_model' => 'embed-test' }
  end

  def teardown
    @chat.messages.delete_all
    SenseiIndexEntry.delete_all
    Setting['plugin_redmine_sensei'] = @previous_settings || {}
  end

  def service(content)
    RedmineSensei::ChatService.new(@chat, :project => @project, :user => @user,
                                          :client => FakeClient.new(content))
  end

  def test_an_empty_question_is_refused_without_a_call
    reply = service('{"answer":"x"}').ask('  ')

    assert_equal 'empty question', reply.error
    assert_empty @chat.messages
  end

  def test_an_answer_is_stored_with_its_citations
    reply = service('{"answer":"Blocked by #1"}').ask('what is blocking the recipe work')

    refute_nil reply.answer
    assert_equal 'Blocked by #1', reply.answer
    roles = @chat.messages.order(:id).pluck(:role)
    assert_equal %w[user assistant], roles
  end

  def test_a_suggested_change_becomes_a_pending_proposal_not_a_write
    rule = SenseiRule.create!(:name => 'Chat rule', :trigger_event => 'issue_created',
                              :instruction => 'x', :allowed_fields => %w[priority_id], :enabled => true)
    original_priority = Issue.find(1).priority_id
    content = '{"answer":"Raise it","proposal":{"changes":{"priority_id":6},"rationale":"blocker"}}'

    reply = service(content).ask('raise the priority please')

    assert reply.proposal, 'a well-formed proposal must be recorded'
    assert_equal 'pending', reply.proposal.status
    assert_equal original_priority, Issue.find(1).reload.priority_id, 'the issue must not change'
    rule.destroy
  end

  def test_a_proposal_outside_the_rule_whitelist_is_dropped
    rule = SenseiRule.create!(:name => 'Narrow', :trigger_event => 'issue_created',
                              :instruction => 'x', :allowed_fields => %w[priority_id], :enabled => true)
    content = '{"answer":"Close it","proposal":{"changes":{"status_id":5},"rationale":"x"}}'

    reply = service(content).ask('close it')

    assert_nil reply.proposal
    assert_equal Issue.find(1).status_id, Issue.find(1).reload.status_id
    rule.destroy
  end

  def test_a_non_json_answer_is_still_usable
    reply = service('Just prose, no JSON.').ask('anything')

    assert_equal 'Just prose, no JSON.', reply.answer
  end

  def test_the_prompt_carries_the_records_and_the_question
    client = FakeClient.new('{"answer":"ok"}')
    RedmineSensei::ChatService.new(@chat, :project => @project, :user => @user,
                                           :client => client).ask('what about printing')

    prompt = client.calls.first.last[:content]
    assert_includes prompt, 'Cannot print recipe'
    assert_includes prompt, 'what about printing'
  end

  def test_an_unconfigured_provider_reports_an_error
    unconfigured = Object.new
    def unconfigured.configured?
      false
    end

    reply = RedmineSensei::ChatService.new(@chat, :project => @project, :user => @user,
                                                   :client => unconfigured).ask('anything')

    assert_equal 'not configured', reply.error
  end

  def test_streaming_yields_the_answer_text_as_it_arrives
    seen = +''
    reply = service('{"answer":"Because #1 is open.","proposal":null}')
            .ask_streaming('why is it blocked') { |delta| seen << delta }

    assert_equal 'Because #1 is open.', seen, 'the caller sees only the answer, not the JSON'
    assert_equal 'Because #1 is open.', reply.answer
  end

  def test_streaming_stores_the_same_rows_as_a_blocking_call
    service('{"answer":"Because #1 is open."}').ask_streaming('why') { |_delta| }

    rows = @chat.messages.to_a
    assert_equal %w[user assistant], rows.map(&:role)
    assert_equal 'Because #1 is open.', rows.last.content
  end

  def test_streaming_emits_nothing_when_the_question_is_empty
    seen = +''
    reply = service('{"answer":"x"}').ask_streaming('   ') { |delta| seen << delta }

    assert_equal 'empty question', reply.error
    assert_equal '', seen
  end

  def test_streaming_still_creates_a_proposal
    proposal_count = SenseiProposal.count
    rule = SenseiRule.create!(:name => 'Stream rule', :trigger_event => 'issue_created',
                              :instruction => 'x', :allowed_fields => %w[priority_id])
    reply = service('{"answer":"Raise it","proposal":{"changes":{"priority_id":6},"rationale":"x"}}')
            .ask_streaming('raise it') { |_delta| }

    assert_not_nil reply.proposal
    assert_equal proposal_count + 1, SenseiProposal.count
  ensure
    rule&.destroy
  end

end
