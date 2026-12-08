# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# Ghost-text completion is an assistant surface: it needs the chat permission on a
# real project, AI-first mode, and it is metered. These tests exist because the
# first implementation had none of those, so it was an open LLM proxy for any
# logged-in user.
class SenseiCompletionsControllerTest < ActionController::TestCase
  tests SenseiCompletionsController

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
  end

  def store(values)
    Setting['plugin_redmine_sensei'] = RedmineSensei.stored_settings.merge(values)
    Setting.clear_cache
  end

  def stub_client(content = ' and then it stops.')
    client = stub('client')
    client.stubs(:configured?).returns(true)
    client.stubs(:chat).returns(
      RedmineSensei::LlmClient::Response.new(:content => content, :model => 'fake',
                                             :prompt_tokens => 11, :completion_tokens => 7,
                                             :latency_ms => 1)
    )
    RedmineSensei::LlmClient.stubs(:new).returns(client)
  end

  # The panel posts a FormData body with an HTML content type, so the session is
  # what authenticates it — this is the path the shipped JavaScript takes.
  def post_completion(text, project_id: @project.identifier)
    post :create, :params => { :project_id => project_id, :text => text }
  end

  def with_rest_api
    previous = Setting.rest_api_enabled?
    Setting.rest_api_enabled = '1'
    yield
  ensure
    Setting.rest_api_enabled = previous
  end

  def test_a_member_with_the_chat_permission_gets_a_completion
    role = Role.create!(:name => 'Completion chat', :permissions => %i[view_project use_sensei_chat])
    grant(2, role)
    @request.session[:user_id] = 2
    stub_client(' and then it stops.')

    post_completion('The printer keeps jamming when the tray is full')

    assert_response :success
    assert_equal 'and then it stops.', JSON.parse(@response.body)['completion']
  ensure
    revoke(2, 'Completion chat')
  end

  def test_a_member_without_the_chat_permission_is_refused
    @request.session[:user_id] = 2
    stub_client

    post_completion('The printer keeps jamming when the tray is full')

    assert_response :forbidden
  end

  def test_a_missing_project_is_refused
    stub_client

    post :create, :params => { :text => 'The printer keeps jamming when the tray is full' }

    assert_response :forbidden
  end

  # The API path authenticates with a key instead of the session, so it is worth
  # one test of its own: an API caller with the permission also gets a completion.
  def test_an_api_caller_with_the_permission_gets_a_completion
    stub_client(' and then it stops.')

    with_rest_api do
      post :create, :params => { :project_id => @project.identifier,
                                 :text => 'The printer keeps jamming when the tray is full',
                                 :key => User.find(1).api_key }, :format => :json
    end

    assert_response :success
    assert_equal 'and then it stops.', JSON.parse(@response.body)['completion']
  end

  def test_default_mode_is_refused
    store('mode' => 'default')
    stub_client

    post_completion('The printer keeps jamming when the tray is full')

    assert_response :forbidden
  end

  def test_a_short_prefix_never_calls_the_provider
    client = stub('client')
    client.stubs(:configured?).returns(true)
    client.expects(:chat).never
    RedmineSensei::LlmClient.stubs(:new).returns(client)

    post_completion('too short')

    assert_response :success
    assert_equal '', JSON.parse(@response.body)['completion']
  end

  # Metering: before the fix nothing was recorded and the per-user limit did not
  # apply to completions at all.
  def test_a_completion_is_counted_against_the_per_user_limit
    stub_client

    post_completion('The printer keeps jamming when the tray is full')

    row = SenseiUsage.today(User.find(1))
    refute_nil row, 'a completion must appear in sensei_usages'
    assert_equal 1, row.calls
    assert_equal 11, row.prompt_tokens
    assert_equal 7, row.completion_tokens
  end

  def test_a_caller_over_the_daily_limit_gets_no_completion_and_no_call
    store('user_daily_call_limit' => '1')
    SenseiUsage.record(User.find(1))
    client = stub('client')
    client.stubs(:configured?).returns(true)
    client.expects(:chat).never
    RedmineSensei::LlmClient.stubs(:new).returns(client)

    post_completion('The printer keeps jamming when the tray is full')

    assert_response :success
    assert_equal '', JSON.parse(@response.body)['completion']
  end

  def test_a_provider_failure_answers_an_empty_completion_not_an_error
    client = stub('client')
    client.stubs(:configured?).returns(true)
    client.stubs(:chat).raises(RedmineSensei::LlmClient::Error, 'boom')
    RedmineSensei::LlmClient.stubs(:new).returns(client)

    post_completion('The printer keeps jamming when the tray is full')

    assert_response :success
    assert_equal '', JSON.parse(@response.body)['completion']
  end

  private

  def grant(user_id, role)
    member = Member.find_by!(:project_id => @project.id, :user_id => user_id)
    member.roles = member.roles.to_a + [role]
    member.save!
  end

  def revoke(user_id, role_name)
    member = Member.find_by(:project_id => @project.id, :user_id => user_id)
    return if member.nil?

    member.reload
    member.roles = member.roles.to_a.reject { |candidate| candidate.name == role_name }
    member.save!
    Role.where(:name => role_name).destroy_all
  end
end
