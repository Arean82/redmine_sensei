# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiRuleTest < ActiveSupport::TestCase
  def build_rule(attributes = {})
    SenseiRule.new({
      :name => 'Triage',
      :trigger_event => 'issue_created',
      :instruction => 'Set a sensible priority.',
      :allowed_fields => %w[priority_id]
    }.merge(attributes))
  end

  def test_allowed_fields_round_trip
    rule = build_rule(:allowed_fields => %w[priority_id subject])
    assert_equal %w[priority_id subject], rule.allowed_fields
  end

  def test_allowed_fields_drops_unknown_names
    rule = build_rule(:allowed_fields => %w[priority_id project_id id])
    assert_equal %w[priority_id], rule.allowed_fields
  end

  def test_allowed_fields_keeps_an_existing_custom_field
    rule = build_rule(:allowed_fields => %w[cf_1])
    assert_equal %w[cf_1], rule.allowed_fields
  end

  def test_allowed_fields_drops_a_custom_field_that_does_not_exist
    rule = build_rule(:allowed_fields => %w[cf_99999 priority_id])
    assert_equal %w[priority_id], rule.allowed_fields
  end

  def test_budget_limits_must_not_be_negative
    rule = build_rule(:daily_call_limit => -1)
    assert_not rule.valid?
  end

  def test_budget_limits_default_to_zero
    rule = build_rule
    assert_equal 0, rule.daily_call_limit
    assert_equal 0, rule.daily_token_limit
  end

  def test_allowed_fields_tolerates_corrupt_json
    rule = build_rule
    rule[:allowed_fields] = '{broken'
    assert_equal [], rule.allowed_fields
  end

  def test_accepts_the_scheduled_trigger
    rule = build_rule(:trigger_event => 'issue_scheduled')
    assert rule.valid?
    assert rule.scheduled?
  end

  def test_scheduling_windows_must_be_positive
    rule = build_rule(:trigger_event => 'issue_scheduled', :stale_days => 0)
    assert_not rule.valid?

    rule = build_rule(:trigger_event => 'issue_scheduled', :cooldown_days => -1)
    assert_not rule.valid?
  end

  def test_requires_known_event
    rule = build_rule(:trigger_event => 'issue_deleted')
    assert_not rule.valid?
  end

  def test_applies_to_matching_project_and_event
    rule = build_rule(:trigger_event => 'issue_created')
    assert rule.applies_to?(Issue.find(1), :created)
  end

  def test_does_not_apply_to_other_project
    rule = build_rule(:project_id => 2)
    assert_not rule.applies_to?(Issue.find(1), :created)
  end

  def test_does_not_apply_when_disabled
    rule = build_rule(:enabled => false)
    assert_not rule.applies_to?(Issue.find(1), :created)
  end

  def test_for_project_includes_global_rules
    project = Project.find(1)
    SenseiRule.create!(:name => 'Global', :trigger_event => 'issue_updated',
                       :instruction => 'x', :allowed_fields => %w[priority_id])
    SenseiRule.create!(:name => 'Other', :project_id => 2, :trigger_event => 'issue_updated',
                       :instruction => 'x', :allowed_fields => %w[priority_id])
    SenseiRule.create!(:name => 'Here', :project_id => project.id, :trigger_event => 'issue_updated',
                       :instruction => 'x', :allowed_fields => %w[priority_id])

    names = SenseiRule.for_project(project).pluck(:name)

    assert_includes names, 'Global'
    assert_includes names, 'Here'
    assert_not_includes names, 'Other'
  end

  def test_requires_at_least_one_allowed_field
    rule = build_rule(:allowed_fields => [])
    assert_not rule.valid?
    assert rule.errors[:allowed_fields].any?
  end

  def test_a_manual_run_applies_whatever_the_trigger_is
    rule = build_rule(:trigger_event => 'issue_created')
    assert rule.applies_to?(Issue.find(1), :manual)
    assert rule.applies_to?(Issue.find(1), 'scheduled')
  end

  def test_for_event_is_unfiltered_for_a_manual_run
    SenseiRule.create!(:name => 'Created', :trigger_event => 'issue_created',
                       :instruction => 'x', :allowed_fields => %w[priority_id])
    SenseiRule.create!(:name => 'Updated', :trigger_event => 'issue_updated',
                       :instruction => 'x', :allowed_fields => %w[priority_id])

    names = SenseiRule.for_event(:manual).pluck(:name)

    assert_includes names, 'Created'
    assert_includes names, 'Updated'
  end

  def test_for_event_still_filters_a_save_event
    SenseiRule.create!(:name => 'Created', :trigger_event => 'issue_created',
                       :instruction => 'x', :allowed_fields => %w[priority_id])
    SenseiRule.create!(:name => 'Updated', :trigger_event => 'issue_updated',
                       :instruction => 'x', :allowed_fields => %w[priority_id])

    assert_equal ['Created'], SenseiRule.for_event(:created).pluck(:name)
    assert_equal ['Updated'], SenseiRule.for_event(:updated).pluck(:name)
  end

  def test_does_not_apply_to_other_event
    rule = build_rule(:trigger_event => 'issue_created')
    assert_not rule.applies_to?(Issue.find(1), :updated)
  end
end
