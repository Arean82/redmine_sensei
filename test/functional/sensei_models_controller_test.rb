# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiModelsControllerTest < ActionController::TestCase
  def setup
    @previous_cache = Rails.cache
    @previous_rest_api = Setting.rest_api_enabled?
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    Setting.rest_api_enabled = '1'
    @request.session[:user_id] = 1
    Setting['plugin_redmine_sensei'] = {
      'endpoint' => 'https://api.example.com/v1', 'api_key' => 'k', 'model' => 'm'
    }
    Setting.clear_cache
  end

  def teardown
    Rails.cache = @previous_cache
    Setting.rest_api_enabled = @previous_rest_api ? '1' : '0'
    Setting['plugin_redmine_sensei'] = {}
    Setting.clear_cache
  end

  def api_key
    User.find(1).api_key
  end

  def stub_catalog(result)
    RedmineSensei::ModelCatalog.stubs(:refresh).returns(result)
    yield
  ensure
    RedmineSensei::ModelCatalog.unstub(:refresh)
  end

  def test_reports_the_number_of_models_and_redirects_back
    result = RedmineSensei::ModelCatalog::Result.new(:models => %w[a b])
    stub_catalog(result) do
      get :index
    end

    assert_redirected_to '/settings/plugin/redmine_sensei'
    assert_equal I18n.t(:notice_sensei_models_found, :count => 2), flash[:notice]
  end

  def test_reports_a_provider_error_and_redirects_back
    result = RedmineSensei::ModelCatalog::Result.new(:models => [], :error => 'provider returned HTTP 401')
    stub_catalog(result) do
      get :index
    end

    assert_redirected_to '/settings/plugin/redmine_sensei'
    assert_includes flash[:error], 'HTTP 401'
  end

  def test_json_returns_the_list
    result = RedmineSensei::ModelCatalog::Result.new(:models => %w[a b])
    stub_catalog(result) do
      get :index, :params => { :key => api_key }, :format => :json
    end

    assert_response :success
    assert_equal %w[a b], JSON.parse(@response.body)['models']
  end

  def test_json_reports_a_provider_failure_as_bad_gateway
    result = RedmineSensei::ModelCatalog::Result.new(:models => [], :error => 'provider returned HTTP 500')
    stub_catalog(result) do
      get :index, :params => { :key => api_key }, :format => :json
    end

    assert_response :bad_gateway
  end

  def test_anonymous_is_redirected
    @request.session[:user_id] = nil
    get :index
    assert_response :redirect
  end
end
