# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# The leader partitions the fields the rule already allows, one worker per group,
# and merges the answers. It must never introduce a field or a value the policy
# would not accept from a single call.
class SenseiAgentsTest < ActiveSupport::TestCase
  def test_plan_groups_known_fields_and_keeps_unknown_ones
    plan = RedmineSensei::Agents.plan(%w[description priority_id name pcf_3])

    assert_equal %w[description], plan['text']
    assert_equal %w[priority_id], plan['references']
    assert_equal %w[name], plan['project']
    assert_equal %w[pcf_3], plan['other']
  end

  def test_enabled_reads_the_setting
    Setting['plugin_redmine_sensei'] = { 'multi_agent' => '1' }
    Setting.clear_cache
    assert RedmineSensei::Agents.enabled?

    Setting['plugin_redmine_sensei'] = { 'multi_agent' => '0' }
    Setting.clear_cache
    refute RedmineSensei::Agents.enabled?
  ensure
    Setting['plugin_redmine_sensei'] = {}
    Setting.clear_cache
  end

  def test_a_worker_only_keeps_the_fields_it_was_given
    run = SenseiRun.new(:prompt_tokens => 0, :completion_tokens => 0)
    run.stubs(:update!)
    # The worker calls analyzer.chat, not analyzer.client.chat: that funnel is what
    # lets the prompt archive see a worker's own messages.
    analyzer = stub(:issue => stub(:id => 1, :subject => 'S', :description => 'D'),
                    :routed_model => 'm', :fallback_model => nil,
                    :chat => RedmineSensei::LlmClient::Response.new(
                      :content => { "changes" => { "description" => "ok", "subject" => "nope" } }.to_json,
                      :completion_tokens => 5
                    ))

    agent = RedmineSensei::Agents::FieldAgent.new(analyzer, run, 'text', %w[description])

    assert_equal({ 'description' => 'ok' }, agent.call)
  end

  def test_the_leader_merges_the_group_answers
    rule = stub(:allowed_fields => %w[description priority_id])
    run = SenseiRun.new(:prompt_tokens => 0, :completion_tokens => 0)
    run.stubs(:update!)
    analyzer = stub(:rule => rule, :issue => stub(:id => 1, :subject => 'S', :description => 'D'),
                    :routed_model => 'm', :fallback_model => nil, :client => nil)
    run.stubs(:model).returns('m')
    run.stubs(:prompt_tokens).returns(1)
    run.stubs(:completion_tokens).returns(2)
    run.stubs(:latency_ms).returns(3)

    RedmineSensei::Agents::FieldAgent.any_instance
                                    .stubs(:call)
                                    .returns({ 'description' => 'text answer' }, { 'priority_id' => 4 })

    merged = RedmineSensei::Agents::Leader.new(analyzer, run).call
    payload = JSON.parse(merged.content)

    assert_equal 'text answer', payload['description']
    assert_equal 4, payload['priority_id']
  end

  def test_a_failing_worker_does_not_lose_the_others
    rule = stub(:allowed_fields => %w[description priority_id])
    run = SenseiRun.new
    run.stubs(:update!)
    run.stubs(:model).returns('m')
    run.stubs(:prompt_tokens).returns(0)
    run.stubs(:completion_tokens).returns(0)
    run.stubs(:latency_ms).returns(0)
    analyzer = stub(:rule => rule, :issue => stub(:id => 1, :subject => 'S', :description => 'D'),
                    :routed_model => 'm', :fallback_model => nil, :client => nil)

    calls = 0
    RedmineSensei::Agents::FieldAgent.any_instance.stubs(:call).with do
      calls += 1
      true
    end.returns(nil, { 'priority_id' => 4 })

    payload = JSON.parse(RedmineSensei::Agents::Leader.new(analyzer, run).call.content)

    assert_equal({ 'priority_id' => 4 }, payload)
  end
end
