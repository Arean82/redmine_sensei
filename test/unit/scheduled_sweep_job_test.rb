# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiScheduledSweepJobTest < ActiveSupport::TestCase
  def setup
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1' }
    Setting.clear_cache
    @project = Project.find(1)
    @project.enabled_module_names = (@project.enabled_module_names + ['sensei']).uniq
    @project.save!
    @issue = Issue.find(1)
  end

  def teardown
    Setting['plugin_redmine_sensei'] = {}
    Setting.clear_cache
  end

  def scheduled_rule(attributes = {})
    SenseiRule.create!({
      :name => 'Sweep',
      :trigger_event => 'issue_scheduled',
      :instruction => 'x',
      :allowed_fields => %w[priority_id],
      :project_id => @project.id,
      :stale_days => 7,
      :cooldown_days => 7,
      :author_id => User.find(1).id
    }.merge(attributes))
  end

  # The provider is not configured in tests, so each attempted analysis records
  # one failed run. Counting those runs is the number of issues the job reached.
  def run_sweep(limit: nil)
    RedmineSensei::ScheduledSweepJob.new.perform(:limit => limit)
  end

  def analysed_count(rule, issue = nil)
    scope = SenseiRun.where(:rule_id => rule.id)
    scope = scope.where(:issue_id => issue.id) if issue
    scope.count
  end

  def age_issue(issue, days)
    issue.update_column(:updated_on, days.days.ago)
    issue.reload
  end

  def test_analyses_an_issue_that_has_not_moved
    rule = scheduled_rule
    age_issue(@issue, 10)

    run_sweep

    assert_operator analysed_count(rule), :>=, 1
  end

  def test_skips_an_issue_that_moved_recently
    rule = scheduled_rule
    @issue.update_column(:updated_on, 1.day.ago)
    @issue.reload

    run_sweep

    assert_equal 0, analysed_count(rule, @issue)
  end

  def test_skips_an_issue_the_rule_already_looked_at_within_the_cooldown
    rule = scheduled_rule
    age_issue(@issue, 10)
    SenseiProposal.create!(:rule => rule, :issue => @issue, :project_id => @project.id,
                           :status => 'pending', :changes => { 'priority_id' => 5 }, :baseline => {})

    run_sweep

    assert_equal 0, analysed_count(rule, @issue), 'the cooled-down issue must not be analysed'
  end

  def test_looks_at_the_issue_again_after_the_cooldown
    rule = scheduled_rule(:cooldown_days => 1)
    age_issue(@issue, 10)
    old = SenseiProposal.create!(:rule => rule, :issue => @issue, :project_id => @project.id,
                                 :status => 'rejected', :changes => { 'priority_id' => 5 }, :baseline => {})
    old.update_column(:created_at, 3.days.ago)

    run_sweep

    assert_operator analysed_count(rule, @issue), :>=, 1
  end

  def test_ignores_rules_that_are_not_scheduled
    rule = scheduled_rule(:trigger_event => 'issue_created')
    age_issue(@issue, 10)

    run_sweep

    assert_equal 0, analysed_count(rule)
  end

  def test_ignores_a_disabled_rule
    rule = scheduled_rule(:enabled => false)
    age_issue(@issue, 10)

    run_sweep

    assert_equal 0, analysed_count(rule)
  end

  def test_honours_the_batch_limit
    rule = scheduled_rule
    Issue.where(:project_id => @project.id).limit(3).each { |issue| age_issue(issue, 10) }

    run_sweep(:limit => 2)

    assert_equal 2, analysed_count(rule)
  end

  def test_does_nothing_when_sensei_is_disabled
    Setting['plugin_redmine_sensei'] = { 'enabled' => '0' }
    Setting.clear_cache
    rule = scheduled_rule
    age_issue(@issue, 10)

    run_sweep

    assert_equal 0, analysed_count(rule)
  end
end
