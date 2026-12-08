# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiBudgetTest < ActiveSupport::TestCase
  def setup
    @issue = Issue.find(1)
    @rule = SenseiRule.create!(:name => 'Triage', :trigger_event => 'issue_created',
                               :instruction => 'x', :allowed_fields => %w[priority_id])
  end

  def teardown
    Setting['plugin_redmine_sensei'] = {}
    Setting.clear_cache
    SenseiProjectBudget.delete_all
  end

  # Named create_run because #run is Minitest's own lifecycle method.
  def create_run(*args)
    SenseiRun.create!(*args)
  end

  def test_allows_everything_without_a_limit
    10.times { create_run(:rule => @rule, :issue => @issue, :status => 'succeeded') }
    assert RedmineSensei::Budget.check(@rule).allowed?
  end

  def test_a_rule_limit_stops_further_calls
    @rule.update!(:daily_call_limit => 2)
    2.times { create_run(:rule => @rule, :issue => @issue, :status => 'succeeded') }

    outcome = RedmineSensei::Budget.check(@rule)

    assert_not outcome.allowed?
    assert_includes outcome.reason, 'call limit'
  end

  # The project ceiling sits between the rule and the plugin: one project can be
  # stopped without editing every rule in it.
  def project_budget(attributes = {})
    SenseiProjectBudget.create!({ :project_id => @issue.project_id, :daily_call_limit => 2,
                                  :daily_token_limit => 0 }.merge(attributes))
  end

  def test_a_project_limit_stops_calls_even_when_the_rule_allows_them
    project_budget
    2.times { create_run(:rule => @rule, :issue => @issue, :project_id => @issue.project_id,
                         :status => 'succeeded') }

    outcome = RedmineSensei::Budget.check(@rule, :project => @issue.project)

    assert_not outcome.allowed?
    assert_includes outcome.reason, 'project daily call limit'
  end

  def test_a_project_limit_counts_only_that_project
    project_budget
    2.times { create_run(:rule => @rule, :issue => @issue, :project_id => @issue.project_id,
                         :status => 'succeeded') }

    other = Project.where.not(:id => @issue.project_id).first

    assert RedmineSensei::Budget.check(@rule, :project => other).allowed?
  end

  def test_a_project_budget_with_no_numbers_imposes_no_ceiling
    project_budget(:daily_call_limit => 0, :daily_token_limit => 0)
    5.times { create_run(:rule => @rule, :issue => @issue, :project_id => @issue.project_id,
                        :status => 'succeeded') }

    assert RedmineSensei::Budget.check(@rule, :project => @issue.project).allowed?
  end

  def test_a_project_token_limit_stops_calls
    project_budget(:daily_call_limit => 0, :daily_token_limit => 100)
    create_run(:rule => @rule, :issue => @issue, :project_id => @issue.project_id,
               :status => 'succeeded', :prompt_tokens => 80, :completion_tokens => 40)

    outcome = RedmineSensei::Budget.check(@rule, :project => @issue.project)

    assert_not outcome.allowed?
    assert_includes outcome.reason, 'project daily token limit'
  end

  def test_skipped_runs_do_not_count_against_the_limit
    @rule.update!(:daily_call_limit => 1)
    create_run(:rule => @rule, :issue => @issue, :status => 'skipped')

    assert RedmineSensei::Budget.check(@rule).allowed?
  end

  def test_plugin_limit_applies_when_the_rule_has_none
    Setting['plugin_redmine_sensei'] = { 'daily_call_limit' => '1' }
    Setting.clear_cache
    create_run(:rule => @rule, :issue => @issue, :status => 'failed')

    outcome = RedmineSensei::Budget.check(@rule)

    assert_not outcome.allowed?
    assert_includes outcome.reason, 'call limit'
  end

  def test_a_rule_limit_is_counted_per_rule
    other = SenseiRule.create!(:name => 'Other', :trigger_event => 'issue_created',
                               :instruction => 'x', :allowed_fields => %w[priority_id],
                               :daily_call_limit => 1)
    @rule.update!(:daily_call_limit => 1)
    create_run(:rule => @rule, :issue => @issue, :status => 'succeeded')

    assert RedmineSensei::Budget.check(other).allowed?, "another rule's calls must not count"
    assert_not RedmineSensei::Budget.check(@rule).allowed?
  end

  def test_token_limit_uses_the_recorded_usage
    @rule.update!(:daily_token_limit => 100)
    create_run(:rule => @rule, :issue => @issue, :status => 'succeeded',
        :prompt_tokens => 60, :completion_tokens => 50)

    outcome = RedmineSensei::Budget.check(@rule)

    assert_not outcome.allowed?
    assert_includes outcome.reason, 'token limit'
  end

  def test_yesterdays_runs_do_not_count
    @rule.update!(:daily_call_limit => 1)
    old = create_run(:rule => @rule, :issue => @issue, :status => 'succeeded')
    old.update_column(:created_at, 2.days.ago)

    assert RedmineSensei::Budget.check(@rule).allowed?
  end
end
