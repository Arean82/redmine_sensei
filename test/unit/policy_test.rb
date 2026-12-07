# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiPolicyTest < ActiveSupport::TestCase
  def setup
    @issue = Issue.find(1)
    @rule = SenseiRule.new(
      :name => 'Triage',
      :trigger_event => 'issue_updated',
      :instruction => 'Keep the issue tidy.',
      :allowed_fields => %w[subject description priority_id assigned_to_id status_id tracker_id]
    )
    @policy = RedmineSensei::Policy.new(@issue, @rule)
  end

  def test_drops_field_not_allowed_by_rule
    rule = SenseiRule.new(:name => 'Narrow', :trigger_event => 'issue_updated',
                          :instruction => 'x', :allowed_fields => %w[priority_id])
    result = RedmineSensei::Policy.new(@issue, rule).filter('tracker_id' => 2)

    assert_equal({}, result.accepted)
    assert result.rejected.key?('tracker_id')
  end

  def test_drops_completely_unknown_field
    result = @policy.filter('project_id' => 2)
    assert_equal({}, result.accepted)
    assert result.rejected.key?('project_id')
  end

  def test_accepts_valid_priority_change
    result = @policy.filter('priority_id' => '5')
    assert_equal({ 'priority_id' => 5 }, result.accepted)
    assert result.errors.empty?
  end

  def test_rejects_priority_that_does_not_exist
    result = @policy.filter('priority_id' => '99999')
    assert_equal({}, result.accepted)
    assert_equal 'priority_id', result.errors.first[:field]
  end

  def test_rejects_non_numeric_priority
    result = @policy.filter('priority_id' => 'urgent')
    assert_equal({}, result.accepted)
    assert result.errors.any?
  end

  def test_drops_change_equal_to_current_value
    result = @policy.filter('priority_id' => @issue.priority_id.to_s)
    assert_equal({}, result.accepted)
    assert result.errors.empty?
    assert result.rejected.empty?
  end

  def test_rejects_empty_subject
    result = @policy.filter('subject' => '   ')
    assert_equal({}, result.accepted)
    assert_equal 'subject', result.errors.first[:field]
  end

  def test_rejects_too_long_subject
    result = @policy.filter('subject' => 'a' * 256)
    assert_equal({}, result.accepted)
    assert_equal 'subject', result.errors.first[:field]
  end

  def test_accepts_subject_at_the_limit
    result = @policy.filter('subject' => 'a' * 255)
    assert_equal 255, result.accepted['subject'].length
  end

  def test_rejects_status_that_does_not_exist
    result = @policy.filter('status_id' => '99999')
    assert_equal({}, result.accepted)
    assert_equal 'status_id', result.errors.first[:field]
  end

  def test_rejects_assignee_who_is_not_assignable
    admin = User.find(1)
    assignable = @issue.project.assignable_users(@issue.tracker).map(&:id)
    skip 'admin happens to be assignable' if assignable.include?(admin.id)

    result = @policy.filter('assigned_to_id' => admin.id.to_s)
    assert_equal({}, result.accepted)
    assert_equal 'assigned_to_id', result.errors.first[:field]
  end

  def test_accepts_nil_assignee_as_unassignment
    @issue.update_column(:assigned_to_id, 2)
    @issue.reload
    result = RedmineSensei::Policy.new(@issue, @rule).filter('assigned_to_id' => nil)
    assert result.accepted.key?('assigned_to_id')
    assert_nil result.accepted['assigned_to_id']
  end

  def test_accepts_a_tracker_enabled_for_the_project
    tracker = @issue.project.trackers.where.not(:id => @issue.tracker_id).first
    skip 'the project has a single tracker' if tracker.nil?

    result = @policy.filter('tracker_id' => tracker.id.to_s)

    assert_equal({ 'tracker_id' => tracker.id }, result.accepted)
  end

  def test_rejects_a_tracker_that_is_not_enabled_for_the_project
    disabled = @issue.project.trackers.where.not(:id => @issue.tracker_id).first
    skip 'the project has a single tracker' if disabled.nil?
    @issue.project.trackers.delete(disabled)

    result = @policy.filter('tracker_id' => disabled.id.to_s)

    assert_equal({}, result.accepted)
    assert_equal 'tracker_id', result.errors.first[:field]
  end

  def custom_field_rule
    SenseiRule.new(:name => 'CF', :trigger_event => 'issue_updated',
                   :instruction => 'x', :allowed_fields => ["cf_1", "cf_6"])
  end

  def test_accepts_a_valid_custom_field_value
    result = RedmineSensei::Policy.new(@issue, custom_field_rule).filter('cf_1' => 'MySQL')

    assert_equal({ 'cf_1' => 'MySQL' }, result.accepted)
    assert result.errors.empty?
  end

  def test_rejects_a_custom_field_value_that_is_not_in_its_list
    result = RedmineSensei::Policy.new(@issue, custom_field_rule).filter('cf_1' => 'NotARealDatabase')

    assert_equal({}, result.accepted)
    assert_equal 'cf_1', result.errors.first[:field]
  end

  def test_rejects_a_custom_field_id_that_does_not_exist
    rule = SenseiRule.new(:name => 'CF', :trigger_event => 'issue_updated',
                          :instruction => 'x', :allowed_fields => %w[priority_id])
    rule[:allowed_fields] = ['cf_99999'].to_json

    result = RedmineSensei::Policy.new(@issue, rule).filter('cf_99999' => 'x')

    assert_equal({}, result.accepted)
    assert result.rejected.key?('cf_99999'), 'a field that is not allowed is rejected, not errored'
  end

  def test_rejects_a_float_custom_field_that_is_not_a_number
    result = RedmineSensei::Policy.new(@issue, custom_field_rule).filter('cf_6' => 'abc')

    assert_equal({}, result.accepted)
    assert_equal 'cf_6', result.errors.first[:field]
  end

  def test_baseline_captures_current_values
    baseline = @policy.baseline(%w[priority_id subject])
    assert_equal @issue.priority_id, baseline['priority_id']
    assert_equal @issue.subject, baseline['subject']
  end

  def test_accepts_a_category_from_the_issues_project
    category = IssueCategory.where(:project_id => @issue.project_id)
                            .where.not(:id => @issue.category_id).first
    skip 'no unused category fixture' if category.nil?

    rule = SenseiRule.create!(:name => 'C', :trigger_event => 'issue_created',
                              :instruction => 'x', :allowed_fields => %w[category_id])
    result = RedmineSensei::Policy.new(@issue, rule).filter('category_id' => category.id)

    assert_equal category.id, result.accepted['category_id']
  end

  def test_refuses_a_category_from_another_project
    other = Project.where.not(:id => @issue.project_id).joins(:issue_categories).first
    skip 'no second project with categories' if other.nil?

    rule = SenseiRule.create!(:name => 'C', :trigger_event => 'issue_created',
                              :instruction => 'x', :allowed_fields => %w[category_id])
    result = RedmineSensei::Policy.new(@issue, rule)
                                  .filter('category_id' => other.issue_categories.first.id)

    assert_empty result.accepted
    assert result.errors.any?
  end

end
