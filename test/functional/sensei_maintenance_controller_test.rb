# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiMaintenanceControllerTest < ActionController::TestCase
  include ActiveJob::TestHelper

  def setup
    @request.session[:user_id] = 1
    Setting['plugin_redmine_sensei'] = { 'retention_days' => '30' }
    Setting.clear_cache

    @issue = Issue.find(1)
    @rule = SenseiRule.create!(:name => 'Triage', :trigger_event => 'issue_updated',
                               :instruction => 'x', :allowed_fields => %w[priority_id])
    @old_run = SenseiRun.create!(:rule => @rule, :issue => @issue, :status => 'succeeded')
    @old_run.update_column(:created_at, 60.days.ago)
    @old_rejected = SenseiProposal.create!(
      :rule => @rule, :issue => @issue, :project_id => @issue.project_id,
      :status => 'rejected', :changes => { 'priority_id' => 5 }, :baseline => {}
    )
    @old_rejected.update_column(:created_at, 60.days.ago)
    @old_applied = SenseiProposal.create!(
      :rule => @rule, :issue => @issue, :project_id => @issue.project_id,
      :status => 'applied', :changes => { 'priority_id' => 5 }, :baseline => {}
    )
    @old_applied.update_column(:created_at, 60.days.ago)
  end

  def teardown
    Setting['plugin_redmine_sensei'] = {}
    Setting.clear_cache
  end

  def test_prune_deletes_expired_rows_and_reports_counts
    post :prune

    assert_redirected_to '/settings/plugin/redmine_sensei'
    assert_equal I18n.t(:notice_sensei_pruned, :runs => 1, :proposals => 1, :audit_entries => 0),
                 flash[:notice]
    assert_nil SenseiRun.find_by(:id => @old_run.id)
    assert_nil SenseiProposal.find_by(:id => @old_rejected.id)
    assert SenseiProposal.find_by(:id => @old_applied.id), 'an applied proposal must survive'
  end

  def test_prune_remembers_when_it_ran
    post :prune

    stored = RedmineSensei.stored_settings['last_pruned_at']
    assert stored.present?
    assert_not_nil RedmineSensei.last_pruned_at
    assert RedmineSensei.last_pruned_at > 1.minute.ago
  end

  def test_prune_keeps_the_other_settings
    Setting['plugin_redmine_sensei'] = { 'retention_days' => '30', 'model' => 'keep-me' }
    Setting.clear_cache

    post :prune

    assert_equal 'keep-me', RedmineSensei.stored_settings['model']
    assert_equal '30', RedmineSensei.stored_settings['retention_days']
  end

  def test_sweep_queues_the_job
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1' }
    Setting.clear_cache
    previous = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    clear_enqueued_jobs

    post :triage

    assert_redirected_to sensei_rules_path
    assert_enqueued_with(:job => RedmineSensei::ScheduledSweepJob)
    assert_equal I18n.t(:notice_sensei_sweep_queued), flash[:notice]
  ensure
    ActiveJob::Base.queue_adapter = previous
    clear_enqueued_jobs
  end

  def test_sweep_refuses_to_queue_when_disabled
    Setting['plugin_redmine_sensei'] = { 'enabled' => '0' }
    Setting.clear_cache
    previous = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    clear_enqueued_jobs

    post :triage

    assert_no_enqueued_jobs
    assert_equal I18n.t(:warning_sensei_disabled), flash[:warning]
  ensure
    ActiveJob::Base.queue_adapter = previous
    clear_enqueued_jobs
  end

  def test_non_admin_is_forbidden
    @request.session[:user_id] = 2
    post :prune
    assert_response :forbidden
  end

  def test_anonymous_is_redirected
    @request.session[:user_id] = nil
    post :prune
    assert_response :redirect
  end
end
