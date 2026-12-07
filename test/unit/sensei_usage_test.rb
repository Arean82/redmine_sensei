# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiUsageTest < ActiveSupport::TestCase
  def setup
    @user = User.find(1)
    SenseiUsage.delete_all
    @previous = Setting['plugin_redmine_sensei']
  end

  def teardown
    SenseiUsage.delete_all
    Setting['plugin_redmine_sensei'] = @previous || {}
  end

  def test_recording_accumulates_within_a_day
    SenseiUsage.record(@user, :prompt_tokens => 10, :completion_tokens => 5)
    SenseiUsage.record(@user, :prompt_tokens => 3, :completion_tokens => 2)

    row = SenseiUsage.today(@user)
    assert_equal 2, row.calls
    assert_equal 13, row.prompt_tokens
    assert_equal 7, row.completion_tokens
  end

  def test_a_second_day_is_a_separate_row
    SenseiUsage.record(@user, :day => Date.current - 1)
    SenseiUsage.record(@user)

    assert_equal 2, SenseiUsage.where(:user_id => @user.id).count
  end

  def test_no_per_user_limit_means_never_over_quota
    Setting['plugin_redmine_sensei'] = { 'user_daily_call_limit' => '0' }
    5.times { SenseiUsage.record(@user) }

    refute SenseiUsage.over_quota?(@user)
  end

  def test_a_per_user_limit_is_enforced
    Setting['plugin_redmine_sensei'] = { 'user_daily_call_limit' => '2' }
    SenseiUsage.record(@user)
    refute SenseiUsage.over_quota?(@user)

    SenseiUsage.record(@user)
    assert SenseiUsage.over_quota?(@user)
  end

  def test_recording_without_a_user_is_a_no_op
    assert_nil SenseiUsage.record(nil)
    assert_equal 0, SenseiUsage.count
  end
end
