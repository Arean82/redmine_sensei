# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# The prompt archive is opt-in and capped. It exists so an auditor can answer
# "what was sent" from the run row instead of a log dive, and it must never write
# anything while the setting is off.
class SenseiPromptArchiveTest < ActiveSupport::TestCase
  def setup
    @issue = Issue.find(1)
    @rule = SenseiRule.create!(:name => 'Archive me', :trigger_event => 'issue_created',
                               :instruction => 'Say something.', :allowed_fields => %w[priority_id])
    @previous = Setting['plugin_redmine_sensei']
  end

  def teardown
    Setting['plugin_redmine_sensei'] = @previous || {}
    Setting.clear_cache
    SenseiRun.where(:rule_id => @rule.id).delete_all
    @rule.destroy
  end

  def enable(value)
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1',
                                         'endpoint' => 'https://api.example.com/v1',
                                         'model' => 'm', 'store_prompts' => value }
    Setting.clear_cache
  end

  # A client that answers without touching the network, so the analysis runs the
  # real path end to end.
  class StubClient
    def initialize(_settings = nil); end

    def configured?
      true
    end

    def chat(_messages, **_options)
      RedmineSensei::LlmClient::Response.new(:content => '{"changes":{}}', :model => 'm',
                                             :prompt_tokens => 10, :completion_tokens => 2,
                                             :latency_ms => 5)
    end
  end

  def analyse
    RedmineSensei::Analyzer.new(:rule => @rule, :issue => @issue, :client => StubClient.new).call
    SenseiRun.where(:rule_id => @rule.id).order(:id).last
  end

  def test_no_prompt_is_stored_while_the_setting_is_off
    enable('0')
    assert_nil analyse.prompt_text
  end

  def test_the_prompt_is_stored_when_the_setting_is_on
    enable('1')
    run = analyse

    assert run.prompt_text.present?
    archived = JSON.parse(run.prompt_text)
    assert archived.is_a?(Array)
    assert archived.first.is_a?(Array), 'each archived entry is the message list of one call'
    assert_equal 'user', archived.first.last['role']
  end

  def test_the_archive_is_capped
    enable('1')
    huge = 'x' * (RedmineSensei::Analyzer::PROMPT_ARCHIVE_LIMIT + 500)
    @issue.update_columns(:description => huge)
    @issue.reload

    run = analyse

    assert_operator run.prompt_text.length, :<=, RedmineSensei::Analyzer::PROMPT_ARCHIVE_LIMIT
  end
end
