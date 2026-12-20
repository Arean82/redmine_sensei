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

  def test_mcp_tab_offers_the_auto_generate_and_xml_download_controls
    enable_sensei
    get :plugin, :params => { :id => 'redmine_sensei', :tab => 'mcp' }

    assert_response :success
    assert_includes @response.body, 'settings[mcp_server_token]'
    assert_includes @response.body, 'sensei_mcp_generate'
    assert_includes @response.body, '/sensei_mcp_settings/export'
    assert_includes @response.body, 'sensei_mcp_endpoint_address'
    assert_select 'input#settings_mcp_server_token[type=password]', 1
  end

  def test_settings_page_is_split_into_tabs
    enable_sensei
    get :plugin, :params => { :id => 'redmine_sensei' }

    assert_response :success
    %w[general provider behaviour retrieval mcp budget].each do |name|
      assert_select "a#tab-#{name}"
      assert_select "div#tab-content-#{name}.tab-content", 1
    end
    # One tab is visible at a time, and the default is the first.
    assert_select 'div#tab-content-general[style]', 0
    assert_select 'div#tab-content-provider[style*="display: none"]', 1
  end

  def test_disabled_plugin_offers_only_the_general_tab
    Setting['plugin_redmine_sensei'] = { 'enabled' => '0' }
    Setting.clear_cache

    get :plugin, :params => { :id => 'redmine_sensei' }

    assert_response :success
    assert_select 'a#tab-general', 1
    %w[provider behaviour retrieval mcp budget].each do |name|
      assert_select "a#tab-#{name}", 0
      # Hidden, never removed: a removed panel would not be posted, so saving
      # would reset every value on it.
      assert_select "div#tab-content-#{name}.tab-content", 1
      assert_select "div#tab-content-#{name}[style*=\"display: none\"]", 1
    end
    assert_select 'div[data-sensei-not-configured]', 1
    assert_includes @response.body, I18n.t(:label_sensei_not_configured_disabled)
  end

  def test_disabled_plugin_ignores_a_tab_query_parameter
    Setting['plugin_redmine_sensei'] = { 'enabled' => '0' }
    Setting.clear_cache

    get :plugin, :params => { :id => 'redmine_sensei', :tab => 'provider' }

    assert_response :success
    assert_select 'a#tab-general.selected'
    assert_select 'div#tab-content-provider[style*="display: none"]', 1
  end

  def test_every_tab_field_is_in_the_dom_even_when_hidden
    get :plugin, :params => { :id => 'redmine_sensei' }

    # Redmine replaces the whole settings hash on save, so a field that is not in
    # the posted body is reset to its default. Hiding a tab must never remove it.
    assert_select 'input[name="settings[endpoint]"]'
    assert_select 'input[name="settings[dry_run]"]'
    assert_select 'textarea[name="settings[system_instructions]"]'
    assert_select 'input[name="settings[semantic_context]"]'
    assert_select 'input[name="settings[mcp_enabled]"]'
    assert_select 'input[name="settings[daily_call_limit]"]'
    assert_select 'div.tab-content input[name="settings[retention_days]"]'
  end

  def test_tab_query_parameter_selects_that_panel
    enable_sensei
    get :plugin, :params => { :id => 'redmine_sensei', :tab => 'budget' }

    assert_response :success
    assert_select 'a#tab-budget.selected'
    assert_select 'div#tab-content-budget[style]', 0
    assert_select 'div#tab-content-general[style*="display: none"]', 1
  end

  def test_unknown_tab_falls_back_to_general
    get :plugin, :params => { :id => 'redmine_sensei', :tab => 'nonsense' }

    assert_response :success
    assert_select 'a#tab-general.selected'
    assert_select 'div#tab-content-general[style]', 0
  end

  def test_unconfigured_plugin_shows_a_notice_linking_to_the_provider_tab
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1' }
    Setting.clear_cache

    get :plugin, :params => { :id => 'redmine_sensei' }

    assert_response :success
    assert_select 'div[data-sensei-not-configured]', 1
    assert_select 'div[data-sensei-not-configured] a[href*="tab=provider"]'
    # A notice, not a lock: the fields stay editable.
    assert_select 'input[name="settings[endpoint]"][disabled]', 0
    assert_select 'input[name="settings[model]"][disabled]', 0
  end

  def enable_sensei(extra = {})
    Setting['plugin_redmine_sensei'] = {
      'enabled' => '1', 'endpoint' => 'https://api.example.com/v1', 'model' => 'gpt-4o-mini'
    }.merge(extra)
    Setting.clear_cache
  end

  def test_configured_plugin_shows_no_notice
    Setting['plugin_redmine_sensei'] = {
      'enabled' => '1', 'endpoint' => 'https://api.example.com/v1', 'model' => 'gpt-4o-mini'
    }
    Setting.clear_cache

    get :plugin, :params => { :id => 'redmine_sensei' }

    assert_response :success
    assert_select 'div[data-sensei-not-configured]', 0
  end

  def test_every_setting_that_the_code_reads_has_a_form_control
    enable_sensei
    get :plugin, :params => { :id => 'redmine_sensei' }

    assert_response :success
    # These two used to be console-only, which meant the manual had to describe a
    # setting no screen showed.
    assert_select 'input[name="settings[scheduled_batch_limit]"]'
    assert_select 'textarea[name="settings[mcp_instructions]"]'
  end

  def test_prune_controls_are_on_the_settings_page
    get :plugin, :params => { :id => 'redmine_sensei' }

    assert_response :success
    assert_select 'a[data-method="post"][href="/sensei_maintenance/prune"]', :text => I18n.t(:button_sensei_prune)
    assert_select 'span.sensei-last-pruned', :text => I18n.t(:label_sensei_never_pruned)
    assert_select 'input[type="hidden"][name="settings[last_pruned_at]"]'
    # button_to here would nest a form and submit the settings form instead.
    assert_select 'form form', 0
    assert_select 'a[href="/sensei_maintenance/prune"][data-method="post"]', 1
  end

  def test_settings_page_shows_the_last_prune_time
    Setting['plugin_redmine_sensei'] = { 'last_pruned_at' => Time.utc(2026, 12, 1, 9, 30).iso8601 }
    Setting.clear_cache

    get :plugin, :params => { :id => 'redmine_sensei' }

    assert_response :success
    assert_select 'span.sensei-last-pruned', :text => /2026/
  end

  # Parsed with string operations, not a regular expression: the first release
  # heading in the changelog must be a bare semantic version (Unreleased is not).
  def latest_changelog_version(path)
    File.readlines(path).each do |line|
      text = line.strip
      next unless text.start_with?('## [')
      next unless text.include?(']')

      candidate = text.delete_prefix('## [').split(']').first.to_s.strip
      parts = candidate.split('.')
      next unless parts.size == 3
      next unless parts.all? { |part| part.to_i.to_s == part }

      return candidate
    end
    nil
  end

  def test_the_plugin_version_matches_the_changelog
    latest = latest_changelog_version(File.expand_path('../../CHANGELOG.md', __dir__))

    assert_not_nil latest, 'the changelog has no released version heading'
    assert_equal latest, RedmineSensei::VERSION,
                 'RedmineSensei::VERSION and the newest CHANGELOG entry disagree'
    assert_includes File.read(File.expand_path('../../README.md', __dir__)),
                    "Version #{RedmineSensei::VERSION}"
  end

  def test_advanced_settings_fields_are_rendered
    get :plugin, :params => { :id => 'redmine_sensei' }

    assert_response :success
    assert_select 'input[name="settings[dry_run]"]'
    assert_select 'textarea[name="settings[system_instructions]"]'
    assert_select 'input[name="settings[max_prompt_journals]"]'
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

  def test_settings_page_offers_the_two_modes
    get :plugin, :params => { :id => 'redmine_sensei' }

    assert_response :success
    assert_select 'select[name="settings[mode]"]'
    assert_includes @response.body, I18n.t('sensei.mode.default')
    assert_includes @response.body, I18n.t('sensei.mode.ai_first')
  end

  def test_aws_fields_are_hidden_unless_bedrock_is_selected
    Setting['plugin_redmine_sensei'] = { 'protocol' => 'openai' }
    Setting.clear_cache
    get :plugin, :params => { :id => 'redmine_sensei' }
    assert_response :success
    assert_select 'fieldset[data-sensei-aws-fields][style*="display: none"]', 1
  end

  def test_aws_fields_are_visible_for_bedrock
    Setting['plugin_redmine_sensei'] = { 'protocol' => 'bedrock' }
    Setting.clear_cache
    get :plugin, :params => { :id => 'redmine_sensei' }
    assert_response :success
    assert_select 'fieldset[data-sensei-aws-fields]', 1
    assert_select 'fieldset[data-sensei-aws-fields][style*="display: none"]', 0
  end

  def test_aws_fields_are_hidden_for_auto
    Setting['plugin_redmine_sensei'] = { 'protocol' => 'auto' }
    Setting.clear_cache
    get :plugin, :params => { :id => 'redmine_sensei' }
    assert_response :success
    assert_select 'fieldset[data-sensei-aws-fields][style*="display: none"]', 1
  end

  def test_aws_fields_are_hidden_when_no_protocol_is_stored
    Setting['plugin_redmine_sensei'] = {}
    Setting.clear_cache
    get :plugin, :params => { :id => 'redmine_sensei' }
    assert_response :success
    assert_select 'fieldset[data-sensei-aws-fields][style*="display: none"]', 1
  end

  def test_saving_a_mode_change_records_an_audit_entry
    Setting['plugin_redmine_sensei'] = { 'mode' => 'default', 'mode_seen' => 'default' }
    before = SenseiAuditEntry.where(:action => 'mode_changed').count

    post :plugin, :params => { :id => 'redmine_sensei',
                               :settings => { :enabled => '1', :mode => 'ai_first' } }

    assert_equal before + 1, SenseiAuditEntry.where(:action => 'mode_changed').count
    entry = SenseiAuditEntry.where(:action => 'mode_changed').newest_first.first
    assert_equal 'ai_first', entry.details['to']
    assert_equal 'default', entry.details['from']
    assert_equal 'ai_first', Setting['plugin_redmine_sensei']['mode_seen']
  end

  def test_saving_the_same_mode_records_nothing
    post :plugin, :params => { :id => 'redmine_sensei',
                               :settings => { :enabled => '1', :mode => 'ai_first' } }
    before = SenseiAuditEntry.where(:action => 'mode_changed').count

    post :plugin, :params => { :id => 'redmine_sensei',
                               :settings => { :enabled => '1', :mode => 'ai_first' } }

    assert_equal before, SenseiAuditEntry.where(:action => 'mode_changed').count
  end

  def test_opening_the_rules_page_records_a_mode_change
    Setting['plugin_redmine_sensei'] = { 'mode' => 'default', 'mode_seen' => 'default' }
    Setting['plugin_redmine_sensei'] = Setting['plugin_redmine_sensei'].merge('mode' => 'ai_first')
    before = SenseiAuditEntry.where(:action => 'mode_changed').count

    rules = SenseiRulesController.new
    @controller = rules
    get :index

    assert_equal before + 1, SenseiAuditEntry.where(:action => 'mode_changed').count
    entry = SenseiAuditEntry.where(:action => 'mode_changed').newest_first.first
    assert_equal 'ai_first', entry.details['to']
    assert_equal 'default', entry.details['from']
  end

  def test_the_first_observation_does_not_invent_a_change
    Setting['plugin_redmine_sensei'] = { 'mode' => 'default', 'mode_seen' => '' }
    before = SenseiAuditEntry.where(:action => 'mode_changed').count

    @controller = SenseiRulesController.new
    get :index

    assert_equal before, SenseiAuditEntry.where(:action => 'mode_changed').count
    assert_equal 'default', Setting['plugin_redmine_sensei']['mode_seen']
  end

  def test_an_unchanged_mode_records_nothing
    Setting['plugin_redmine_sensei'] = { 'mode' => 'ai_first', 'mode_seen' => 'ai_first' }
    before = SenseiAuditEntry.where(:action => 'mode_changed').count

    @controller = SenseiRulesController.new
    get :index

    assert_equal before, SenseiAuditEntry.where(:action => 'mode_changed').count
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

  def test_the_rule_form_offers_the_target_choice
    get :new

    assert_response :success
    assert_select 'select[name="sensei_rule[target_type]"]'
    assert_includes @response.body, I18n.t('sensei.target.project')
    # An issue rule, the default, offers the issue fields and not project ones.
    assert_select 'input[name="sensei_rule[allowed_fields][]"][value="priority_id"]'
    assert_select 'input[name="sensei_rule[allowed_fields][]"][value="name"]', 0
  end

  def test_the_rule_form_offers_kind_and_skill
    RedmineSensei.register_skill('formbinder', :label => 'Form binder')
    get :new

    assert_response :success
    assert_select 'select[name="sensei_rule[kind]"]'
    assert_select 'select[name="sensei_rule[skill_key]"]'
    assert_includes @response.body, 'Form binder'
  ensure
    RedmineSensei.reset_skills!
    RedmineSensei::BuiltinTools.register_all!
  end

  def test_a_rule_can_be_saved_with_a_skill_binding
    RedmineSensei.register_skill('formbinder', :label => 'Form binder')
    assert_difference 'SenseiRule.count', 1 do
      post :create, :params => {
        :sensei_rule => {
          :name => 'Bound rule', :trigger_event => 'issue_created', :instruction => 'x',
          :kind => 'classification', :skill_key => 'formbinder',
          :allowed_fields => %w[priority_id], :enabled => '1'
        }
      }
    end

    rule = SenseiRule.order(:id => :desc).first
    assert_equal 'classification', rule.kind
    assert_equal 'formbinder', rule.skill_key
    assert rule.skill?
  ensure
    rule&.destroy
    RedmineSensei.reset_skills!
    RedmineSensei::BuiltinTools.register_all!
  end

  def test_a_project_rule_is_stored_with_its_target_and_project_fields
    field = "#{RedmineSensei::PROJECT_CUSTOM_FIELD_PREFIX}#{ProjectCustomField.find(3).id}"

    assert_difference 'SenseiRule.count', 1 do
      post :create, :params => {
        :sensei_rule => {
          :name => 'Project metadata', :trigger_event => 'issue_created',
          :instruction => 'Keep the project record current.',
          :target_type => 'project', :allowed_fields => ['name', field], :enabled => '1'
        }
      }
    end

    rule = SenseiRule.order(:id => :desc).first
    assert_equal 'project', rule.target_type
    assert rule.project_target?
    assert_equal ['name', field], rule.allowed_fields
  ensure
    rule&.destroy
  end

  def test_a_project_rule_that_carries_an_issue_field_is_rejected
    assert_no_difference 'SenseiRule.count' do
      post :create, :params => {
        :sensei_rule => {
          :name => 'Mixed', :trigger_event => 'issue_created', :instruction => 'x',
          :target_type => 'project', :allowed_fields => %w[priority_id]
        }
      }
    end
    assert_response :success, 'the form is re-rendered with the error'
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

  def test_rules_page_summarises_rejection_reasons
    issue = Issue.find(1)
    rule = SenseiRule.create!(:name => 'Triage', :trigger_event => 'issue_updated',
                              :instruction => 'x', :allowed_fields => %w[priority_id])
    SenseiProposal.create!(:rule => rule, :issue => issue, :project_id => issue.project_id,
                           :status => 'rejected', :rejection_reason => 'hallucinated',
                           :changes => {}, :baseline => {})

    get :index

    assert_response :success
    assert_includes @response.body, I18n.t('sensei.rejection.hallucinated')
  end

  def test_rules_page_offers_the_sweep_action
    get :index
    assert_select 'a[href="/sensei_maintenance/triage"][data-method="post"]'
  end

  def test_rule_form_offers_the_scheduled_trigger_and_windows
    get :new

    assert_response :success
    assert_includes @response.body, 'issue_scheduled'
    assert_select 'input[name="sensei_rule[stale_days]"]'
    assert_select 'input[name="sensei_rule[cooldown_days]"]'
  end

  def test_anonymous_is_redirected
    @request.session[:user_id] = nil
    get :index
    assert_response :redirect
  end


end
