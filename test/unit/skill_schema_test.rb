# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiSkillSchemaTest < ActiveSupport::TestCase
  def rule(attributes = {})
    SenseiRule.new({
      :name => 'Kinded',
      :trigger_event => 'issue_created',
      :instruction => 'Do the thing.',
      :allowed_fields => %w[priority_id]
    }.merge(attributes))
  end

  def test_a_rule_defaults_to_a_field_edit
    record = rule
    assert record.save
    assert_equal 'field_edit', record.reload.kind
    assert_equal 1, record.version
    assert_nil record.skill_key
    refute record.skill?
  end

  def test_an_unknown_kind_is_refused
    record = rule(:kind => 'sorcery')
    refute record.valid?
    assert_includes record.errors[:kind].join, 'not included'
  end

  def test_every_declared_kind_is_accepted
    SenseiRule::KINDS.each do |kind|
      record = rule(:kind => kind)
      assert record.valid?, "#{kind} should be a valid kind: #{record.errors.full_messages}"
    end
  end

  def test_version_must_be_positive
    refute rule(:version => 0).valid?
    assert rule(:version => 2).valid?
  end

  def test_tools_round_trip_through_json
    record = rule(:tools => %w[search_issues read_issue])
    assert_equal %w[search_issues read_issue], record.tools
    assert record.save
    assert_equal %w[search_issues read_issue], record.reload.tools
  end

  def test_tools_are_empty_when_never_set
    assert_equal [], rule.tools
  end

  def test_inputs_round_trip_and_tolerate_nonsense
    record = rule(:inputs => { 'question' => { 'type' => 'string' } })
    assert_equal 'string', record.inputs['question']['type']

    record.inputs_payload = 'not json'
    assert_equal({}, record.inputs)

    record.inputs_payload = '["a"]'
    assert_equal({}, record.inputs)
  end

  def test_a_skill_key_marks_the_rule_as_skill_bound
    # A binding now has to name a registered skill: a typo would otherwise fall
    # back to the rule's own instruction without anybody noticing.
    RedmineSensei.register_skill('triage.v1', :label => 'Triage v1')
    record = rule(:skill_key => 'triage.v1')

    assert record.skill?
    assert record.save
    assert_equal 'triage.v1', record.reload.skill_key
  ensure
    RedmineSensei.reset_skills!
    RedmineSensei::BuiltinTools.register_all!
  end

  def test_a_skill_key_that_names_nothing_is_refused
    record = rule(:skill_key => 'triage.v1')

    assert record.skill?
    refute record.valid?
    assert record.errors[:skill_key].any?
  end

  def test_a_proposal_defaults_to_a_field_edit_output
    proposal = SenseiProposal.create!(:rule => nil, :issue => Issue.find(1),
                                      :project_id => Issue.find(1).project_id,
                                      :status => 'pending',
                                      :changes => { 'priority_id' => 5 }, :baseline => {})
    assert_equal 'field_edit', proposal.reload.output_kind
    assert proposal.field_edit?
  end

  def test_an_unknown_output_kind_is_refused
    proposal = SenseiProposal.new(:issue => Issue.find(1), :project_id => 1,
                                  :status => 'pending', :output_kind => 'poem')
    refute proposal.valid?
    assert_includes proposal.errors[:output_kind].join, 'not included'
  end

  def test_output_payload_round_trips_and_tolerates_nonsense
    proposal = SenseiProposal.new
    proposal.output = { 'text' => 'hello' }
    assert_equal 'hello', proposal.output['text']

    proposal.output_payload = 'nope'
    assert_equal({}, proposal.output)
  end
end
