# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiDispatcherTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  def setup
    @previous_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @issue = Issue.find(1)
    @rule = SenseiRule.create!(:name => 'Triage', :trigger_event => 'issue_created',
                               :instruction => 'x', :allowed_fields => %w[priority_id])
  end

  def teardown
    Setting['plugin_redmine_sensei'] = {}
    ActiveJob::Base.queue_adapter = @previous_adapter
    clear_enqueued_jobs
  end

  def test_enqueues_a_job_when_enabled
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1' }

    assert_enqueued_with(:job => RedmineSensei::AnalyzeIssueJob) do
      RedmineSensei::Dispatcher.issue_saved(@issue, :created)
    end
  end

  def test_does_nothing_when_disabled
    Setting['plugin_redmine_sensei'] = { 'enabled' => '0' }

    assert_no_enqueued_jobs do
      RedmineSensei::Dispatcher.issue_saved(@issue, :created)
    end
  end

  def test_does_nothing_while_dispatch_is_suppressed
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1' }

    RedmineSensei.without_dispatch do
      assert_no_enqueued_jobs do
        RedmineSensei::Dispatcher.issue_saved(@issue, :created)
      end
    end
  end

  def test_does_nothing_when_no_rule_matches
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1' }
    @rule.update!(:enabled => false)

    assert_no_enqueued_jobs do
      RedmineSensei::Dispatcher.issue_saved(@issue, :created)
    end
  end

  def test_update_without_a_governed_change_is_ignored
    assert_not RedmineSensei::Dispatcher.relevant_event?(@issue, :updated)
  end

  def test_update_with_a_governed_change_is_relevant
    @issue.update!(:subject => 'Changed subject')
    assert RedmineSensei::Dispatcher.relevant_event?(@issue, :updated)
  end

  def test_created_event_is_always_relevant
    assert RedmineSensei::Dispatcher.relevant_event?(@issue, :created)
  end
end
