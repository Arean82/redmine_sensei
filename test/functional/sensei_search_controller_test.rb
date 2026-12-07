# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiSearchControllerTest < ActionController::TestCase
  tests SenseiSearchController

  class FakeClient
    def embed(text, model:)
      lowered = text.to_s.downcase
      %w[recipe print broken].map { |word| lowered.include?(word) ? 1.0 : 0.0 } + [0.1]
    end
  end

  def setup
    @request.session[:user_id] = 1
    @project = Project.find(1)
    enabled = @project.enabled_module_names + ['sensei']
    @project.enabled_module_names = enabled.uniq
    @project.save!
    SenseiIndexEntry.delete_all
    SenseiIndexEntry.create!(:kind => 'issue', :record_id => 1, :issue_id => 1,
                             :project_id => @project.id, :title => 'Cannot print recipe',
                             :snippet => 'printing is broken', :model => 'embed-test',
                             :values => [1.0, 1.0, 1.0, 0.1])
    previous = Setting['plugin_redmine_sensei']
    Setting['plugin_redmine_sensei'] = {
      'endpoint' => 'https://api.example.com/v1', 'api_key' => 'k',
      'embedding_model' => 'embed-test', 'enabled' => '1', 'mode' => 'ai_first'
    }
    Setting.clear_cache
    @previous = previous
  end

  def teardown
    SenseiIndexEntry.delete_all
    Setting['plugin_redmine_sensei'] = @previous || {}
    Setting.clear_cache
  end

  def with_fake_client
    original = RedmineSensei::Retriever.instance_method(:initialize)
    RedmineSensei::Retriever.send(:define_method, :initialize) do |settings = RedmineSensei.settings, client: nil|
      @settings = settings
      @client = FakeClient.new
    end
    yield
  ensure
    RedmineSensei::Retriever.send(:define_method, :initialize, original)
  end

  def test_the_page_renders_without_a_query
    get :index, :params => { :project_id => @project.identifier }

    assert_response :success
    assert_includes @response.body, I18n.t('label_sensei_search_prompt')
  end

  def test_a_query_returns_results_as_json
    previous = Setting.rest_api_enabled?
    Setting.rest_api_enabled = '1'
    with_fake_client do
      get :index, :params => { :project_id => @project.identifier, :q => 'recipe broken',
                               :key => User.find(1).api_key },
                  :format => :json
    end
    Setting.rest_api_enabled = previous

    assert_response :success
    body = JSON.parse(@response.body)
    assert_equal 'recipe broken', body['query']
    assert_operator body['results'].length, :>, 0
    assert_equal 'issue', body['results'].first['kind']
  end

  def test_a_query_renders_results_in_html
    with_fake_client do
      get :index, :params => { :project_id => @project.identifier, :q => 'recipe' }
    end

    assert_response :success
    assert_includes @response.body, 'Cannot print recipe'
  end

  def test_a_user_without_the_permission_is_refused
    @request.session[:user_id] = nil

    get :index, :params => { :project_id => @project.identifier }

    # Anonymous cannot see the project at all, so Redmine's own before_action
    # answers 403 before the plugin's permission check runs.
    assert_response :forbidden
  end

  # Retrieval is an AI-first capability, so Default closes it even for a project
  # member who may read proposals.
  def test_default_mode_refuses_the_search_page
    Setting['plugin_redmine_sensei'] = RedmineSensei.stored_settings.merge('mode' => 'default')
    Setting.clear_cache

    get :index, :params => { :project_id => @project.identifier, :q => 'recipe' }

    assert_response :forbidden
  end

  def test_an_unknown_project_is_not_found
    get :index, :params => { :project_id => 'no-such-project' }

    assert_response :not_found
  end
end
