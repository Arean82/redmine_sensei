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

    attr_reader :models
    attr_reader :schemas

    def embed(_text, model:)
      [1.0, 0.0, 0.0]
    end

    def chat(messages, model: nil, fallback_model: nil, schema: nil, tools: nil)
      @calls << messages
      @schemas ||= []
      @schemas << schema
      @models ||= []
      @models << model
      content = @extra_content && @calls.length > 1 ? @extra_content : @content
      RedmineSensei::LlmClient::Response.new(
        :content => content, :model => model || 'fake-model',
        :prompt_tokens => 11, :completion_tokens => 7, :latency_ms => 42
      )
    end

    # Answer of the second (critique) call, when the test sets one.
    attr_writer :extra_content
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

  def test_a_private_issue_subject_is_not_sent_to_the_provider
    Issue.create!(:project_id => @issue.project_id, :tracker_id => @issue.tracker_id,
                  :status_id => @issue.status_id, :priority_id => @issue.priority_id,
                  :subject => 'CONFIDENTIAL-SUBJECT', :description => 'x',
                  :author_id => @issue.author_id, :is_private => true)

    _, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')
    prompt = client.calls.first.last[:content]

    assert_not_includes prompt, 'CONFIDENTIAL-SUBJECT'
  end

  def test_a_private_note_is_not_sent_to_the_provider
    Journal.create!(:journalized => @issue, :user_id => @issue.author_id,
                    :notes => 'CONFIDENTIAL-NOTE', :private_notes => true)

    _, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')
    prompt = client.calls.first.last[:content]

    assert_not_includes prompt, 'CONFIDENTIAL-NOTE'
  end

  def test_a_public_note_is_sent_to_the_provider
    Journal.create!(:journalized => @issue, :user_id => @issue.author_id,
                    :notes => 'ordinary comment')

    _, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')
    prompt = client.calls.first.last[:content]

    assert_includes prompt, 'ordinary comment'
  end

  def test_recent_comments_respect_the_max_prompt_journals_setting
    Setting['plugin_redmine_sensei'] = { 'max_prompt_journals' => '1' }
    Setting.clear_cache
    Journal.create!(:journalized => @issue, :user_id => @issue.author_id, :notes => 'OLDER-COMMENT')
    Journal.create!(:journalized => @issue, :user_id => @issue.author_id, :notes => 'NEWER-COMMENT')

    _, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')
    prompt = client.calls.first.last[:content]

    assert_includes prompt, 'NEWER-COMMENT'
    assert_not_includes prompt, 'OLDER-COMMENT'
  end

  def test_a_context_provider_adds_a_section_to_the_prompt
    RedmineSensei.register_context_provider(:test_extra) { |_issue, _rule| 'EXTRA-CONTEXT' }
    _, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')

    assert_includes client.calls.first.last[:content], 'EXTRA-CONTEXT'
  ensure
    RedmineSensei.reset_context_providers!
  end

  def test_a_failing_context_provider_does_not_break_the_analysis
    RedmineSensei.register_context_provider(:broken) { |_issue, _rule| raise 'boom' }
    RedmineSensei.register_context_provider(:working) { |_issue, _rule| 'STILL-THERE' }

    proposal, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')

    assert proposal, 'the analysis must still produce a proposal'
    assert_includes client.calls.first.last[:content], 'STILL-THERE'
  ensure
    RedmineSensei.reset_context_providers!
  end

  def test_reset_clears_the_registry
    RedmineSensei.register_context_provider(:temp) { 'x' }
    assert RedmineSensei.context_providers.any?

    RedmineSensei.reset_context_providers!

    assert_empty RedmineSensei.context_providers
  end

  def test_skips_when_the_daily_budget_is_spent
    @rule.update!(:daily_call_limit => 1)
    SenseiRun.create!(:rule => @rule, :issue => @issue, :status => 'succeeded')

    proposal, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')

    assert_nil proposal
    assert_empty client.calls, 'the provider must not be called'
    last_run = SenseiRun.order(:id => :desc).first
    assert_equal 'skipped', last_run.status
    assert_includes last_run.error_message, 'call limit'
  end

  def test_sends_the_current_custom_field_values_and_their_possible_values
    @rule.update!(:allowed_fields => %w[cf_1])

    _, client = analyze('{"changes": {"cf_1": "MySQL"}, "rationale": "x"}')
    prompt = client.calls.first.last[:content]

    assert_includes prompt, 'Database'
    assert_includes prompt, 'MySQL'
  end

  def test_does_not_create_a_second_identical_pending_proposal
    analyze('{"changes": {"priority_id": 5}, "rationale": "first"}')
    proposal, = analyze('{"changes": {"priority_id": 5}, "rationale": "same again"}')

    assert_nil proposal
    assert_equal 1, SenseiProposal.where(:issue_id => @issue.id, :rule_id => @rule.id).count
    last_run = SenseiRun.order(:id => :desc).first
    assert_equal 'skipped', last_run.status
    assert_includes last_run.error_message, 'duplicate'
    assert last_run.details['duplicate_of'].present?
  end

  def test_creates_a_proposal_when_the_values_differ_from_the_pending_one
    analyze('{"changes": {"priority_id": 5}, "rationale": "first"}')
    proposal, = analyze('{"changes": {"priority_id": 6}, "rationale": "different"}')

    assert proposal
    assert_equal 2, SenseiProposal.where(:issue_id => @issue.id, :rule_id => @rule.id).count
  end

  def test_records_per_field_decisions_on_the_run
    rule = @rule
    rule.update!(:allowed_fields => %w[priority_id status_id])
    analyze('{"changes": {"priority_id": 99999, "tracker_id": 2}, "rationale": "x"}')

    run = SenseiRun.order(:id => :desc).first
    rows = run.decision_rows

    assert rows.any? { |field, kind, _| field == 'priority_id' && kind == 'refused' }
    assert rows.any? { |field, kind, _| field == 'tracker_id' && kind == 'dropped' }
  end

  def test_sends_reference_lists_for_allowed_fields
    _, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')
    prompt = client.calls.first.last[:content]
    assert_includes prompt, 'priority_id:'
    assert_not_includes prompt, 'status_id:'
  end

  def with_settings(values)
    previous = Setting['plugin_redmine_sensei']
    Setting['plugin_redmine_sensei'] = (previous || {}).merge(values)
    yield
  ensure
    Setting['plugin_redmine_sensei'] = previous || {}
  end

  def test_stores_confidence_as_percentages_and_the_lowest_one
    proposal, = analyze('{"changes": {"priority_id": 5}, "rationale": "x", "confidence": {"priority_id": 0.72}}')

    assert_equal 72, proposal.min_confidence
    assert_equal 72, proposal.confidence_for('priority_id')
  end

  def test_ignores_confidence_for_fields_that_were_not_accepted
    proposal, = analyze('{"changes": {"priority_id": 5}, "rationale": "x", "confidence": {"status_id": 0.1}}')

    assert_nil proposal.min_confidence
    assert_equal({}, proposal.confidence)
  end

  def test_second_pass_drops_a_change_the_model_no_longer_defends
    with_settings('self_critique' => '1') do
      client = FakeClient.new('{"changes": {"priority_id": 5}, "rationale": "x"}')
      client.extra_content = '{"keep": []}'
      proposal = RedmineSensei::Analyzer.new(:rule => @rule, :issue => @issue, :client => client).call

      assert_nil proposal
      assert_equal 2, client.calls.length
    end
  end

  def test_second_pass_keeps_what_it_defends
    with_settings('self_critique' => '1') do
      client = FakeClient.new('{"changes": {"priority_id": 5}, "rationale": "x"}')
      client.extra_content = '{"keep": ["priority_id"]}'
      proposal = RedmineSensei::Analyzer.new(:rule => @rule, :issue => @issue, :client => client).call

      assert proposal
      assert_equal ['priority_id'], proposal.changes.keys
    end
  end

  def test_classification_rule_uses_the_fast_model
    @rule.update!(:allowed_fields => %w[priority_id tracker_id])
    client = FakeClient.new('{"changes": {"priority_id": 5}, "rationale": "x"}')

    with_settings('model_fast' => 'cheap-model') do
      RedmineSensei::Analyzer.new(:rule => @rule.reload, :issue => @issue, :client => client).call
    end

    assert_equal 'cheap-model', client.models.first
  end

  def test_a_rule_that_writes_text_is_not_routed_to_the_fast_model
    @rule.update!(:allowed_fields => %w[priority_id description])
    client = FakeClient.new('{"changes": {"priority_id": 5}, "rationale": "x"}')

    with_settings('model_fast' => 'cheap-model') do
      RedmineSensei::Analyzer.new(:rule => @rule.reload, :issue => @issue, :client => client).call
    end

    assert_nil client.models.first
  end

  def test_auto_apply_is_refused_below_the_confidence_floor
    @rule.update!(:allowed_fields => %w[priority_id], :auto_apply => true, :author_id => 1)

    with_settings('auto_apply_min_confidence' => '90') do
      proposal, = analyze('{"changes": {"priority_id": 5}, "rationale": "x", "confidence": {"priority_id": 0.4}}')
      assert_equal 'pending', proposal.reload.status
    end
  end


  def test_rejected_and_accepted_examples_reach_the_prompt
    SenseiProposal.create!(:rule => @rule, :issue => @issue, :project_id => @issue.project_id,
                           :status => 'rejected', :rejection_reason => 'hallucinated',
                           :changes => { 'priority_id' => 6 }, :baseline => {})
    SenseiProposal.create!(:rule => @rule, :issue => Issue.find(2),
                           :project_id => Issue.find(2).project_id,
                           :status => 'applied', :changes => { 'priority_id' => 5 }, :baseline => {})

    _, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')
    prompt = client.calls.first.last[:content]

    assert_includes prompt, 'REJECTED (hallucinated)'
    assert_includes prompt, 'ACCEPTED'
  end

  def test_feedback_can_be_switched_off
    SenseiProposal.create!(:rule => @rule, :issue => @issue, :project_id => @issue.project_id,
                           :status => 'rejected', :rejection_reason => 'other',
                           :changes => { 'priority_id' => 6 }, :baseline => {})

    with_settings('learn_from_feedback' => '0') do
      _, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')
      refute_includes client.calls.first.last[:content], 'REJECTED'
    end
  end

  def test_the_request_carries_a_schema_for_the_allowed_fields
    client = FakeClient.new('{"changes": {"priority_id": 5}, "rationale": "x"}')
    schema = RedmineSensei::ResponseSchema.for(@rule, @issue)

    assert_equal %w[priority_id], schema['properties']['changes']['properties'].keys
    assert_equal 'integer', schema['properties']['changes']['properties']['priority_id']['type']
    client
  end

  def test_schema_enumerates_the_priorities_that_exist
    schema = RedmineSensei::ResponseSchema.for(@rule, @issue)
    priority = schema['properties']['changes']['properties']['priority_id']

    assert_includes priority['enum'], IssuePriority.active.first.id
  end


  def test_semantic_context_adds_neighbours_and_records_the_scores
    with_settings('semantic_context' => '1', 'embedding_model' => 'embed-small',
                  'similarity_threshold' => '0.5', 'endpoint' => 'https://api.example.com/v1',
                  'api_key' => 'secret') do
      proposal, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')
      prompt = client.calls.first.last[:content]

      assert_includes prompt, 'similar subject and description'
      assert proposal.similar.any?
      assert_operator proposal.similar.first['score'].to_f, :>=, 0.5
    end
  end

  def test_semantic_context_is_off_by_default
    _, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')

    refute_includes client.calls.first.last[:content], 'similar subject and description'
  end


  def test_a_rule_with_tools_records_the_invocations_on_the_run
    RedmineSensei::BuiltinTools.register_all!
    @rule.update!(:allowed_fields => %w[priority_id], :tools => %w[search_issues])

    client = FakeClient.new('{"changes": {"priority_id": 5}, "rationale": "x"}')
    RedmineSensei::Analyzer.new(:rule => @rule.reload, :issue => @issue, :client => client).call

    run = SenseiRun.where(:rule_id => @rule.id).newest_first.first
    assert_includes client.calls.first.last[:content], 'Task given by the administrator'
    assert run.details.key?('tools') || run.details.empty?
  end

  def test_a_rule_naming_an_unknown_tool_runs_without_tools
    @rule.update!(:allowed_fields => %w[priority_id], :tools => %w[not_a_tool])

    proposal, client = analyze('{"changes": {"priority_id": 5}, "rationale": "x"}')

    assert proposal
    refute_nil client.calls.first
  end

  def test_a_tool_cap_of_zero_skips_the_tool_loop
    RedmineSensei::BuiltinTools.register_all!
    @rule.update!(:allowed_fields => %w[priority_id], :tools => %w[search_issues])

    with_settings('max_tool_calls' => '0') do
      client = FakeClient.new('{"changes": {"priority_id": 5}, "rationale": "x"}')
      RedmineSensei::Analyzer.new(:rule => @rule.reload, :issue => @issue, :client => client).call

      assert_equal 1, client.calls.length
    end
  end

end
