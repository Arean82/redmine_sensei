# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiAdminTest < ActionController::TestCase
  tests SettingsController

  def setup
    @previous_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    @request.session[:user_id] = 1
  end

  def teardown
    Rails.cache = @previous_cache
  end

  def test_plugin_settings_page_renders
    get :plugin, :params => { :id => 'redmine_sensei' }
    assert_response :success
    assert_includes @response.body, 'settings[endpoint]'
    assert_includes @response.body, 'settings[max_pending_proposals]'
    assert_includes @response.body, I18n.t(:label_sensei_models_empty)
  end

  def test_prune_controls_are_on_the_settings_page
    get :plugin, :params => { :id => 'redmine_sensei' }

    assert_response :success
    assert_select 'a[data-method="post"][href="/sensei_maintenance/prune"]', :text => I18n.t(:button_sensei_prune)
    assert_select 'span.sensei-last-pruned', :text => I18n.t(:label_sensei_never_pruned)
    assert_select 'input[type="hidden"][name="settings[last_pruned_at]"]'
  end

  def test_settings_page_shows_the_last_prune_time
    Setting['plugin_redmine_sensei'] = { 'last_pruned_at' => Time.utc(2026, 12, 1, 9, 30).iso8601 }
    Setting.clear_cache

    get :plugin, :params => { :id => 'redmine_sensei' }

    assert_response :success
    assert_select 'span.sensei-last-pruned', :text => /2026/
  end

  def test_model_field_offers_the_cached_list
    settings = RedmineSensei.settings
    key = RedmineSensei::ModelCatalog.cache_key(settings)
    Rails.cache.write(key, %w[model-a model-b])
    Rails.cache.write("#{key}/at", Time.current)

    get :plugin, :params => { :id => 'redmine_sensei' }

    assert_response :success
    assert_includes @response.body, 'sensei-model-options'
    assert_includes @response.body, 'model-a'
    assert_includes @response.body, 'model-b'
    assert_includes @response.body, I18n.t(:button_sensei_detect_models)
  end
end

class SenseiRulesControllerTest < ActionController::TestCase
  def setup
    @request.session[:user_id] = 1
  end

  def test_index_renders
    get :index
    assert_response :success
  end

  def test_index_warns_when_sensei_is_disabled
    Setting['plugin_redmine_sensei'] = {}
    Setting.clear_cache

    get :index

    assert_includes @response.body, I18n.t(:warning_sensei_disabled)
  end

  def test_index_does_not_warn_when_sensei_is_configured
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1', 'endpoint' => 'https://api.example.com/v1',
                                         'model' => 'm', 'api_key' => 'k' }
    Setting.clear_cache

    get :index

    assert_not_includes @response.body, I18n.t(:warning_sensei_disabled)
    assert_not_includes @response.body, I18n.t(:warning_sensei_not_configured)
  end

  def test_new_renders
    get :new
    assert_response :success
  end

  def test_create_stores_the_rule
    assert_difference 'SenseiRule.count', 1 do
      post :create, :params => {
        :sensei_rule => {
          :name => 'Triage new issues',
          :trigger_event => 'issue_created',
          :instruction => 'Set a priority.',
          :allowed_fields => %w[priority_id status_id],
          :enabled => '1'
        }
      }
    end
    assert_response :redirect

    rule = SenseiRule.order(:id).last
    assert_equal %w[priority_id status_id], rule.allowed_fields
    assert rule.enabled?
  end

  def test_create_rejects_an_unknown_event
    assert_no_difference 'SenseiRule.count' do
      post :create, :params => {
        :sensei_rule => {
          :name => 'Bad', :trigger_event => 'issue_deleted', :instruction => 'x'
        }
      }
    end
    assert_response :success
  end

  def test_update_changes_the_rule
    rule = SenseiRule.create!(:name => 'Old', :trigger_event => 'issue_created',
                              :instruction => 'x', :allowed_fields => %w[priority_id])
    put :update, :params => { :id => rule.id, :sensei_rule => { :name => 'New', :instruction => 'y' } }
    assert_response :redirect
    assert_equal 'New', rule.reload.name
  end

  def test_destroy_removes_the_rule
    rule = SenseiRule.create!(:name => 'Old', :trigger_event => 'issue_created',
                              :instruction => 'x', :allowed_fields => %w[priority_id])
    assert_difference 'SenseiRule.count', -1 do
      delete :destroy, :params => { :id => rule.id }
    end
  end

  def test_anonymous_is_redirected
    @request.session[:user_id] = nil
    get :index
    assert_response :redirect
  end
end
