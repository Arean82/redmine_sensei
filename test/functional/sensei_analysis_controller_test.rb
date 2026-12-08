# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiAnalysisControllerTest < ActionController::TestCase
  include ActiveJob::TestHelper

  def setup
    @previous_rest_api = Setting.rest_api_enabled?
    Setting.rest_api_enabled = '1'
    @request.session[:user_id] = 1
    @issue = Issue.find(1)
    @project = @issue.project
    @project.enabled_module_names = (@project.enabled_module_names + ['sensei']).uniq
    @project.save!
  end

  def teardown
    Setting['plugin_redmine_sensei'] = {}
    Setting.rest_api_enabled = @previous_rest_api ? '1' : '0'
  end

  # API requests authenticate with the user's API key, not the session: Redmine
  # treats a JSON request as an API call and ignores the session for it.
  def post_analyze(format = :json)
    params = { :project_id => @project.id, :issue_id => @issue.id }
    params[:key] = User.find(1).api_key if format == :json
    post :create, :params => params, :format => format
  end

  def test_reports_that_sensei_is_disabled
    Setting['plugin_redmine_sensei'] = { 'enabled' => '0' }

    post_analyze

    assert_response :unprocessable_entity
    assert_includes @response.body, 'disabled'
  end

  def test_reports_when_no_rule_applies
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1' }

    post_analyze

    assert_response :unprocessable_entity
    assert_includes @response.body, 'no enabled Sensei rule'
  end

  def test_a_request_without_the_async_flag_is_queued
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1' }
    SenseiRule.create!(:name => 'Triage', :trigger_event => 'issue_created',
                       :instruction => 'x', :allowed_fields => %w[priority_id],
                       :project_id => @project.id)
    previous = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    clear_enqueued_jobs

    assert_enqueued_with(:job => RedmineSensei::AnalyzeIssueJob, :args => [@issue.id, 'manual']) do
      post_analyze
    end
  ensure
    ActiveJob::Base.queue_adapter = previous
  end

  def test_async_zero_keeps_the_inline_path
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1' }
    SenseiRule.create!(:name => 'Triage', :trigger_event => 'issue_created',
                       :instruction => 'x', :allowed_fields => %w[priority_id],
                       :project_id => @project.id)
    previous = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    clear_enqueued_jobs
    RedmineSensei::Analyzer.any_instance.stubs(:call).returns(nil)

    assert_no_enqueued_jobs do
      post :create, :params => { :project_id => @project.id, :issue_id => @issue.id,
                                 :async => '0', :key => User.find(1).api_key }, :format => :json
    end
  ensure
    ActiveJob::Base.queue_adapter = previous
  end

  def test_async_enqueues_the_job_with_the_manual_event
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1' }
    SenseiRule.create!(:name => 'Triage', :trigger_event => 'issue_created',
                       :instruction => 'x', :allowed_fields => %w[priority_id],
                       :project_id => @project.id)
    previous = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    clear_enqueued_jobs

    assert_enqueued_with(:job => RedmineSensei::AnalyzeIssueJob,
                         :args => [@issue.id, 'manual']) do
      post :create, :params => { :project_id => @project.id, :issue_id => @issue.id,
                                 :async => '1', :key => User.find(1).api_key }, :format => :json
    end

    assert_response :accepted
    assert_equal true, JSON.parse(@response.body)['queued']
  ensure
    ActiveJob::Base.queue_adapter = previous
    clear_enqueued_jobs
  end

  def test_html_request_redirects_to_the_issue
    Setting['plugin_redmine_sensei'] = { 'enabled' => '0' }

    post_analyze(:html)

    assert_response :redirect
    assert_match %r{/issues/#{@issue.id}}, @response.location
  end

  def test_anonymous_is_denied
    @request.session[:user_id] = nil
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1' }

    post_analyze(:html)

    assert_response :redirect
  end
end
