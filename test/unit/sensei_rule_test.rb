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

  def test_allowed_fields_tolerates_corrupt_json
    rule = build_rule
    rule[:allowed_fields] = '{broken'
    assert_equal [], rule.allowed_fields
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

  def test_does_not_apply_to_other_event
    rule = build_rule(:trigger_event => 'issue_created')
    assert_not rule.applies_to?(Issue.find(1), :updated)
  end
end
