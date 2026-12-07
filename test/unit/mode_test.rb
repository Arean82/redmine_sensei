# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiModeTest < ActiveSupport::TestCase
  def with_settings(values)
    previous = Setting['plugin_redmine_sensei']
    Setting['plugin_redmine_sensei'] = (previous || {}).merge(values)
    yield
  ensure
    Setting['plugin_redmine_sensei'] = previous || {}
  end

  def test_default_mode_when_nothing_is_stored
    with_settings({}) do
      assert_equal 'default', RedmineSensei.mode
      assert RedmineSensei.default_mode?
      refute RedmineSensei.ai_first?
    end
  end

  def test_an_unknown_mode_falls_back_to_default
    with_settings('mode' => 'something-else') do
      assert_equal 'default', RedmineSensei.mode
      assert RedmineSensei.default_mode?
    end
  end

  def test_ai_first_is_reported
    with_settings('mode' => 'ai_first') do
      assert RedmineSensei.ai_first?
      refute RedmineSensei.default_mode?
    end
  end

  def test_ai_first_capabilities_stay_off_until_they_exist
    with_settings('mode' => 'ai_first') do
      refute RedmineSensei.skills?
      refute RedmineSensei.chat?
      refute RedmineSensei.retrieval?
      refute RedmineSensei.global_surface?
    end
  end

  def test_capabilities_are_off_in_default_mode
    with_settings('mode' => 'default') do
      refute RedmineSensei.skills?
      refute RedmineSensei.chat?
      refute RedmineSensei.retrieval?
    end
  end

  def test_the_mode_list_is_closed
    assert_equal %w[default ai_first], RedmineSensei::MODES
    assert_equal 'default', RedmineSensei::DEFAULT_MODE
  end
end
