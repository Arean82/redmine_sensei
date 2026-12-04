# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiAnalyzerTest < ActiveSupport::TestCase
  class FakeClient
    attr_reader :calls

    def initialize(content, configured: true)
      @content = content
      @configured = configured
      @calls = []
    end

    def configured?
      @configured
    end

    def chat(messages)
      @calls << messages
      RedmineSensei::LlmClient::Response.new(
        :content => @content, :model => 'fake-model',
        :prompt_tokens => 11, :completion_tokens => 7, :latency_ms => 42
      )
    end
  end

  def setup
    @issue = Issue.find(1)
    @rule = SenseiRule.create!(
      :name => 'Triage',
      :trigger_event => 'issue_created',
      :instruction => 'Set a sensible priority.',
      :allowed_fields => %w[priority_id]
    )
  end

  def teardown
    Setting['plugin_redmine_sensei'] = {}
  end

  def analyze(content, configured: true)
    client = FakeClient.new(content, :configured => configured)
    proposal = RedmineSensei::Analyzer.new(:rule => @rule, :issue => @issue, :client => client).call
    [proposal, client]
  end

  def test_creates_a_proposal_from_valid_json
    proposal, = analyze('{"changes": {"priority_id": 5}, "rationale": "severe issue"}')

    assert proposal
    assert_equal 'pending', proposal.status
    assert_equal({ 'priority_id' => 5 }, proposal.changes)
    assert_equal 'severe issue', proposal.rationale
    assert_equal 'fake-model', proposal.model
  end

  def test_drops_fields_the_rule_does_not_allow
    proposal, = analyze('{"changes": {"priority_id": 5, "status_id": 2}, "rationale": "x"}')

    assert_equal({ 'priority_id' => 5 }, proposal.changes)
    audit = SenseiAuditEntry.where(:proposal_id => proposal.id, :action => 'proposed').last
    assert audit.details['skipped'].key?('status_id')
  end

  def test_accepts_json_wrapped_in_a_fence
    proposal, = analyze("```json\n{\"changes\": {\"priority_id\": 5}, \"rationale\": \"x\"}\n```")
    assert proposal
  end

  def test_records_a_failed_run_when_the_answer_is_not_json
    proposal, = analyze('I think this issue is urgent.')

    assert_nil proposal
    assert_equal 'failed', SenseiRun.order(:id).last.status
  end

  def test_records_a_failed_run_when_not_configured
    proposal, client = analyze('{}', :configured => false)

    assert_nil proposal
    assert_empty client.calls
    assert_equal 'failed', SenseiRun.order(:id).last.status
  end

  def test_skips_when_no_change_survives_policy
    proposal, = analyze('{"changes": {"status_id": 2}, "rationale": "x"}')

    assert_nil proposal
    assert_equal 'skipped', SenseiRun.order(:id).last.status
  end

  def test_skips_when_the_pending_limit_is_reached
    Setting['plugin_redmine_sensei'] = { 'max_pending_proposals' => '1' }
    1.upto(1) do |index|
      SenseiProposal.create!(
        :rule => @rule, :issue => @issue, :project_id => @issue.project_id,
        :status => 'pending', :changes => { 'priority_id' => index }, :baseline => {}
      )
    end

    proposal, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')
    assert_nil proposal
    assert_empty client.calls
    assert_equal 'skipped', SenseiRun.order(:id).last.status
  end

  def test_auto_apply_applies_a_safe_change
    @rule.update!(:auto_apply => true)
    proposal, = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')

    assert_equal 'applied', proposal.reload.status
    assert_equal 5, @issue.reload.priority_id
  end

  def test_auto_apply_does_not_apply_a_change_that_needs_review
    @rule.update!(:auto_apply => true, :allowed_fields => %w[status_id])
    status_id = IssueStatus.where(:is_closed => false).where.not(:id => @issue.status_id).first.id

    proposal, = analyze(%({"changes": {"status_id": #{status_id}}, "rationale": "x"}))

    assert_equal 'pending', proposal.reload.status
    assert_not_equal status_id, @issue.reload.status_id
  end

  def test_sends_reference_lists_for_allowed_fields
    _, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')
    prompt = client.calls.first.last[:content]
    assert_includes prompt, 'priority_id:'
    assert_not_includes prompt, 'status_id:'
  end
end
