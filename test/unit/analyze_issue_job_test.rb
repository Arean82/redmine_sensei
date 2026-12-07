# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# The job is the only place that turns an event into rule executions, so the
# manual/scheduled distinction is asserted here rather than through the rake
# task or the controller.
class SenseiAnalyzeIssueJobTest < ActiveSupport::TestCase
  def setup
    @issue = Issue.find(1)
    @created_rule = SenseiRule.create!(:name => 'On create', :trigger_event => 'issue_created',
                                       :instruction => 'x', :allowed_fields => %w[priority_id],
                                       :project_id => @issue.project_id)
  end

  # Counts Analyzer#call without touching a provider.
  def run_job(event)
    calls = []
    analyzer = Object.new
    analyzer.define_singleton_method(:call) do
      calls << :called
      nil
    end
    RedmineSensei::Analyzer.stubs(:new).returns(analyzer)

    RedmineSensei::AnalyzeIssueJob.new.perform(@issue.id, event)
    calls.size
  ensure
    RedmineSensei::Analyzer.unstub(:new)
  end

  def test_manual_event_runs_rules_that_are_triggered_by_a_save
    assert_equal 1, run_job('manual')
  end

  def test_scheduled_event_runs_rules_that_are_triggered_by_a_save
    assert_equal 1, run_job('scheduled')
  end

  def test_created_event_runs_the_created_rule
    assert_equal 1, run_job('created')
  end

  def test_updated_event_skips_the_created_rule
    assert_equal 0, run_job('updated')
  end

  def test_a_disabled_rule_is_never_run
    @created_rule.update!(:enabled => false)
    assert_equal 0, run_job('manual')
  end

  def test_a_rule_of_another_project_is_not_run
    @created_rule.update!(:project_id => 2)
    assert_equal 0, run_job('manual')
  end

  def test_unknown_issue_is_ignored
    assert_nothing_raised do
      RedmineSensei::AnalyzeIssueJob.new.perform(999_999, 'manual')
    end
  end
end
