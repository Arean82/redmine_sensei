# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiSettingsTest < ActiveSupport::TestCase
  def teardown
    store_settings({})
    ENV.delete(RedmineSensei::API_KEY_ENV)
  end

  # Setting caches plugin settings per process, so a test that changes them more
  # than once has to clear the cache explicitly.
  def store_settings(hash)
    Setting['plugin_redmine_sensei'] = hash
    Setting.clear_cache
  end

  def test_defaults_are_returned_when_nothing_is_stored
    settings = RedmineSensei.settings

    assert_equal '0', settings['enabled']
    assert_equal '60', settings['request_timeout']
    assert_equal '90', settings['retention_days']
    assert_equal RedmineSensei::DEFAULT_SETTINGS.keys.sort, settings.keys.sort
  end

  def test_stored_values_win_over_defaults
    store_settings('enabled' => '1', 'model' => 'gpt-x')

    assert RedmineSensei.enabled?
    assert_equal 'gpt-x', RedmineSensei.settings['model']
    assert_equal '60', RedmineSensei.settings['request_timeout']
  end

  def test_environment_api_key_wins_over_the_stored_one
    store_settings('api_key' => 'stored')
    ENV[RedmineSensei::API_KEY_ENV] = 'from-env'

    assert_equal 'from-env', RedmineSensei.api_key
  end

  def test_stored_api_key_is_used_without_the_environment
    store_settings('api_key' => 'stored')

    assert_equal 'stored', RedmineSensei.api_key
  end

  def test_invalid_numbers_fall_back_to_defaults
    store_settings(
      'request_timeout' => 'abc', 'max_pending_proposals' => '-3', 'retention_days' => ''
    )

    assert_equal 60, RedmineSensei.request_timeout
    assert_equal 3, RedmineSensei.max_pending_proposals
    assert_equal 90, RedmineSensei.retention_days
  end

  def test_valid_numbers_are_read
    store_settings(
      'request_timeout' => '15', 'max_pending_proposals' => '5', 'retention_days' => '7'
    )

    assert_equal 15, RedmineSensei.request_timeout
    assert_equal 5, RedmineSensei.max_pending_proposals
    assert_equal 7, RedmineSensei.retention_days
  end

  def test_temperature_is_clamped
    store_settings('temperature' => '9')
    assert_equal 2.0, RedmineSensei.temperature

    store_settings('temperature' => '-1')
    assert_equal 0.0, RedmineSensei.temperature

    store_settings('temperature' => 'not-a-number')
    assert_equal 0.2, RedmineSensei.temperature
  end

  def test_last_pruned_at_is_nil_when_unset_or_invalid
    store_settings({})
    assert_nil RedmineSensei.last_pruned_at

    store_settings('last_pruned_at' => 'not a time')
    assert_nil RedmineSensei.last_pruned_at

    store_settings('last_pruned_at' => Time.utc(2026, 12, 1, 9, 30).iso8601)
    assert_equal Time.utc(2026, 12, 1, 9, 30), RedmineSensei.last_pruned_at
  end

  def test_without_dispatch_is_nestable_and_restores_the_previous_state
    assert_not RedmineSensei.dispatch_suppressed?

    RedmineSensei.without_dispatch do
      assert RedmineSensei.dispatch_suppressed?
      RedmineSensei.without_dispatch do
        assert RedmineSensei.dispatch_suppressed?
      end
      assert RedmineSensei.dispatch_suppressed?
    end

    assert_not RedmineSensei.dispatch_suppressed?
  end

  def test_without_dispatch_restores_after_an_exception
    assert_raises(RuntimeError) do
      RedmineSensei.without_dispatch { raise 'boom' }
    end

    assert_not RedmineSensei.dispatch_suppressed?
  end
end
