# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# The report was unreachable: it used Redmine's generic `authorize`, which resolves
# against AccessControl, and no permission mapped to sensei_reports#show — so even
# an administrator got 403. These tests pin the permission, the mode gate and the
# metering that replaced it.
class SenseiReportsControllerTest < ActionController::TestCase
  tests SenseiReportsController

  def setup
    @project = Project.find(1)
    @project.enabled_module_names = (@project.enabled_module_names + ['sensei']).uniq
    @project.save!
    @previous = Setting['plugin_redmine_sensei']
    store('enabled' => '1', 'mode' => 'ai_first',
          'endpoint' => 'https://api.example.com/v1', 'api_key' => 'k', 'model' => 'm',
          'user_daily_call_limit' => '0')
    @request.session[:user_id] = 1
    SenseiUsage.delete_all
  end

  def teardown
    Setting['plugin_redmine_sensei'] = @previous || {}
    Setting.clear_cache
    SenseiUsage.delete_all
    revoke
  end

  def store(values)
    Setting['plugin_redmine_sensei'] = RedmineSensei.stored_settings.merge(values)
    Setting.clear_cache
  end

  def grant(permissions)
    role = Role.create!(:name => 'Report reader', :permissions => permissions)
    member = Member.find_by!(:project_id => @project.id, :user_id => 2)
    member.roles = member.roles.to_a + [role]
    member.save!
    role
  end

  def revoke
    member = Member.find_by(:project_id => @project.id, :user_id => 2)
    if member
      member.reload
      member.roles = member.roles.to_a.reject { |role| role.name == 'Report reader' }
      member.save!
    end
    Role.where(:name => 'Report reader').destroy_all
  end

  def stub_client
    client = stub('client')
    client.stubs(:configured?).returns(true)
    client.stubs(:chat).returns(
      RedmineSensei::LlmClient::Response.new(:content => "- one\n- two", :model => 'fake',
                                             :prompt_tokens => 20, :completion_tokens => 9,
                                             :latency_ms => 1)
    )
    RedmineSensei::LlmClient.stubs(:new).returns(client)
  end

  def test_an_administrator_reaches_the_page
    stub_client

    get :show, :params => { :project_id => @project.identifier }

    assert_response :success
    assert_select 'table.list'
    assert_includes @response.body, I18n.t(:label_sensei_report)
  end

  def test_a_member_with_the_report_permission_reaches_the_page
    grant(%i[view_project view_sensei_reports])
    @request.session[:user_id] = 2
    stub_client

    get :show, :params => { :project_id => @project.identifier }

    assert_response :success
  end

  def test_a_member_without_the_report_permission_is_refused
    grant(%i[view_project])
    @request.session[:user_id] = 2
    stub_client

    get :show, :params => { :project_id => @project.identifier }

    assert_response :forbidden
  end

  def test_default_mode_is_refused_even_for_an_administrator
    store('mode' => 'default')
    stub_client

    get :show, :params => { :project_id => @project.identifier }

    assert_response :forbidden
  end

  def with_rest_api
    previous = Setting.rest_api_enabled?
    Setting.rest_api_enabled = '1'
    yield
  ensure
    Setting.rest_api_enabled = previous
  end

  # A JSON request is an API request to Redmine, which ignores the session and
  # authenticates by key, so this path needs both.
  def test_the_json_contract_carries_metrics_and_summary
    stub_client

    with_rest_api do
      get :show, :params => { :project_id => @project.identifier, :days => 30,
                              :key => User.find(1).api_key }, :format => :json
    end

    assert_response :success
    body = JSON.parse(@response.body)
    assert_equal 30, body['metrics']['days']
    %w[open_issues overdue_issues stale_issues hours_logged comments_count].each do |key|
      assert body['metrics'].key?(key), "metrics must include #{key}"
    end
    assert_equal "- one\n- two", body['summary']
  end

  # Metering: before the fix a report called the provider without a usage row, so
  # the per-user limit did not apply to it.
  def test_generating_a_report_is_counted
    stub_client

    get :show, :params => { :project_id => @project.identifier }

    row = SenseiUsage.today(User.find(1))
    refute_nil row, 'a report must appear in sensei_usages'
    assert_equal 1, row.calls
    assert_equal 20, row.prompt_tokens
    assert_equal 9, row.completion_tokens
  end

  def test_an_over_quota_caller_gets_the_fallback_summary_without_a_call
    store('user_daily_call_limit' => '1')
    SenseiUsage.record(User.find(1))
    client = stub('client')
    client.stubs(:configured?).returns(true)
    client.expects(:chat).never
    RedmineSensei::LlmClient.stubs(:new).returns(client)

    get :show, :params => { :project_id => @project.identifier }

    assert_response :success
    assert_includes @response.body, I18n.t('sensei.report.fallback',
                                           :open => @project.issues.open.count,
                                           :overdue => @project.issues.open.where('due_date < ?', Date.current).count,
                                           :stale => @project.issues.open.where('updated_on < ?', 14.days.ago).count,
                                           :hours => TimeEntry.where(:project_id => @project.id).where('spent_on >= ?', 7.days.ago.to_date).sum(:hours).to_f.round(2),
                                           :comments => 0,
                                           :days => 7).split(',').first
  end

  def test_no_provider_falls_back_to_a_deterministic_sentence
    client = stub('client')
    client.stubs(:configured?).returns(false)
    RedmineSensei::LlmClient.stubs(:new).returns(client)

    get :show, :params => { :project_id => @project.identifier }

    assert_response :success
    assert_nil SenseiUsage.today(User.find(1)), 'no provider means no call and no usage row'
  end
end
