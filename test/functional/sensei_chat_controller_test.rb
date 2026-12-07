# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiChatControllerTest < ActionController::TestCase
  tests SenseiChatController

  # Stands in for ChatService so the controller can be tested without a provider.
  class StubService
    def initialize(reply)
      @reply = reply
    end

    def ask(_question)
      @reply
    end
  end

  def setup
    @request.session[:user_id] = 1
    @project = Project.find(1)
    @project.enabled_module_names = (@project.enabled_module_names + ['sensei']).uniq
    @project.save!
    SenseiChat.delete_all
    SenseiChatMessage.delete_all
    @previous_settings = Setting['plugin_redmine_sensei']
    Setting['plugin_redmine_sensei'] = @previous_settings.to_h.merge(
      'enabled' => '1', 'mode' => 'ai_first', 'endpoint' => 'https://api.example.com/v1',
      'api_key' => 'k', 'model' => 'm', 'embedding_model' => 'embed-test'
    )
    # The string key and the symbol key the model reads through are cached
    # separately, so a write has to be followed by a clear to be visible.
    Setting.clear_cache
  end

  def teardown
    Setting['plugin_redmine_sensei'] = @previous_settings || {}
    Setting.clear_cache
    SenseiChat.delete_all
    SenseiChatMessage.delete_all
  end

  def store(values)
    Setting['plugin_redmine_sensei'] = RedmineSensei.stored_settings.merge(values)
    Setting.clear_cache
  end

  def stub_service(reply)
    @controller.define_singleton_method(:service) { StubService.new(reply) }
  end

  def reply(answer: nil, citations: [], proposal: nil, error: nil)
    RedmineSensei::ChatService::Reply.new(:answer => answer, :citations => citations,
                                          :proposal => proposal, :error => error)
  end

  def with_rest_api
    previous = Setting.rest_api_enabled?
    Setting.rest_api_enabled = '1'
    yield
  ensure
    Setting.rest_api_enabled = previous
  end

  def test_the_panel_renders_in_ai_first_mode
    get :show, :params => { :project_id => @project.identifier }

    assert_response :success
    assert_select 'form#sensei-chat-form'
    assert_includes @response.body, I18n.t('label_sensei_chat_empty')
  end

  def test_the_panel_is_refused_in_default_mode
    store('mode' => 'default')

    get :show, :params => { :project_id => @project.identifier }

    assert_response :forbidden
  end

  def test_anonymous_is_refused
    @request.session[:user_id] = nil

    get :show, :params => { :project_id => @project.identifier }

    assert_response :forbidden
  end

  def test_a_json_question_returns_the_answer
    stub_service(reply(:answer => 'Because #1 is open'))

    with_rest_api do
      post :create, :params => { :project_id => @project.identifier,
                                 :question => 'why is it blocked',
                                 :key => User.find(1).api_key }, :format => :json
    end

    assert_response :success
    assert_equal 'Because #1 is open', JSON.parse(@response.body)['answer']
  end

  def test_a_suggested_proposal_returns_its_id
    proposal = SenseiProposal.create!(:issue => Issue.find(1), :project_id => @project.id,
                                      :status => 'pending', :changes => { 'priority_id' => 6 },
                                      :baseline => {})
    stub_service(reply(:answer => 'Raise it', :proposal => proposal))

    with_rest_api do
      post :create, :params => { :project_id => @project.identifier,
                                 :question => 'raise it',
                                 :key => User.find(1).api_key }, :format => :json
    end

    assert_equal proposal.id, JSON.parse(@response.body)['proposal_id']
  end

  def test_an_error_is_reported_with_a_422
    stub_service(reply(:error => 'empty question'))

    with_rest_api do
      post :create, :params => { :project_id => @project.identifier, :question => '  ',
                                 :key => User.find(1).api_key }, :format => :json
    end

    assert_response :unprocessable_entity
    assert_equal 'empty question', JSON.parse(@response.body)['error']
  end

  def test_a_user_without_the_chat_permission_is_refused
    # Role 2 has no sensei permissions at all.
    @request.session[:user_id] = 2

    get :show, :params => { :project_id => @project.identifier }

    assert_response :forbidden
  end

  # The mode gate runs on top of the permission, not instead of it: having
  # use_sensei_chat is not enough while the plugin is in Default mode.
  def test_the_mode_wins_over_the_chat_permission
    role = Role.create!(:name => 'Sensei chat', :permissions => %i[view_project use_sensei_chat])
    member = Member.find_by!(:project_id => @project.id, :user_id => 2)
    member.roles = member.roles.to_a + [role]
    member.save!
    @request.session[:user_id] = 2

    get :show, :params => { :project_id => @project.identifier }
    assert_response :success, 'AI-first mode serves a member who may use the chat'

    store('mode' => 'default')

    get :show, :params => { :project_id => @project.identifier }
    assert_response :forbidden, 'Default mode closes the panel for the same member'
  end
end
