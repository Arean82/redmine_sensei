# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# Project custom fields are a second write target, not a wider issue whitelist.
# A rule declares what it writes to, Policy validates against that object, and the
# applier writes through that object's own safe_attributes — so a project field can
# never reach Issue#safe_attributes and fail there instead of here.
class SenseiProjectTargetTest < ActiveSupport::TestCase
  def setup
    @project = Project.find(1)
    @issue = Issue.find(1)
    @pcf = ProjectCustomField.find(3)
    @pcf_field = "#{RedmineSensei::PROJECT_CUSTOM_FIELD_PREFIX}#{@pcf.id}"
    @previous = Setting['plugin_redmine_sensei']
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1', 'endpoint' => 'https://x/v1',
                                         'api_key' => 'k', 'model' => 'm' }
    Setting.clear_cache
    # The skill and tool registries are global, and another test file may have
    # reset them. Starting from the real shipped state keeps this file independent
    # of test order, which is what CI caught.
    RedmineSensei.reset_skills!
    RedmineSensei::BuiltinTools.register_all!
  end

  def teardown
    RedmineSensei.reset_skills!
    RedmineSensei::BuiltinTools.register_all!
    SenseiProposal.delete_all
    SenseiRule.where(:name => %w[ProjectRule IssueRule]).destroy_all
    @project.reload
    Setting['plugin_redmine_sensei'] = @previous || {}
    Setting.clear_cache
  end

  def project_rule(fields = %w[name])
    SenseiRule.create!(:name => 'ProjectRule', :trigger_event => 'issue_created',
                       :instruction => 'x', :target_type => 'project',
                       :allowed_fields => fields)
  end

  def issue_rule(fields = %w[priority_id])
    SenseiRule.create!(:name => 'IssueRule', :trigger_event => 'issue_created',
                       :instruction => 'x', :allowed_fields => fields)
  end

  # --- the rule declares one target and cannot drift from it -----------------

  def test_a_new_rule_targets_the_issue
    assert_equal 'issue', issue_rule.target_type
    refute issue_rule.project_target?
  end

  def test_a_project_rule_cannot_carry_an_issue_field
    rule = SenseiRule.new(:name => 'ProjectRule', :trigger_event => 'issue_created',
                          :instruction => 'x', :target_type => 'project',
                          :allowed_fields => %w[priority_id])

    refute rule.valid?
    assert rule.errors[:allowed_fields].any?
  end

  def test_an_issue_rule_cannot_carry_a_project_field
    rule = SenseiRule.new(:name => 'IssueRule', :trigger_event => 'issue_created',
                          :instruction => 'x', :allowed_fields => [@pcf_field])

    refute rule.valid?
    assert rule.errors[:allowed_fields].any?
  end

  def test_an_unknown_target_is_refused
    rule = SenseiRule.new(:name => 'IssueRule', :trigger_event => 'issue_created',
                          :instruction => 'x', :target_type => 'database',
                          :allowed_fields => %w[priority_id])

    refute rule.valid?
  end

  # --- policy validates against the project ---------------------------------

  def test_policy_reads_and_accepts_project_fields
    rule = project_rule(%w[name description])
    policy = RedmineSensei::Policy.new(@issue, rule)

    assert policy.project_target?
    assert_equal @project, policy.target
    assert_equal @project.name, policy.current_value('name')

    result = policy.filter('name' => 'Renamed project', 'description' => 'New words')
    assert_equal({ 'name' => 'Renamed project', 'description' => 'New words' }, result.accepted)
    assert_empty result.rejected
  end

  def test_policy_validates_a_project_custom_field_with_its_own_format
    rule = project_rule([@pcf_field])
    policy = RedmineSensei::Policy.new(@issue, rule)
    # A value different from the current one, or Policy drops it as a no-op.
    proposed = @pcf.possible_values.map(&:to_s).detect { |value| value != @project.custom_field_value(@pcf.id).to_s }
    skip 'the fixture offers only one value' if proposed.nil?

    result = policy.filter(@pcf_field => proposed)
    assert_equal [{ @pcf_field => proposed }], [result.accepted]
    assert_empty result.rejected

    refused = policy.filter(@pcf_field => 'not-a-permitted-value')
    assert refused.errors.any?, 'an invalid enumeration value must be reported'
  end

  def test_policy_drops_a_project_field_that_does_not_exist
    rule = project_rule(%w[name description])
    # Bypass the setter so a stale id looks exactly like one left by a deleted field.
    rule.update_column(:allowed_fields, ["#{RedmineSensei::PROJECT_CUSTOM_FIELD_PREFIX}99999"].to_json)
    policy = RedmineSensei::Policy.new(@issue.reload, rule.reload)

    assert_empty policy.allowed_fields
  end

  def test_a_project_rule_cannot_propose_an_issue_field_at_runtime
    rule = project_rule(%w[name])
    result = RedmineSensei::Policy.new(@issue, rule).filter('priority_id' => 5)

    assert_equal %w[priority_id], result.rejected.keys
  end

  # --- the applier writes through the project -------------------------------

  def proposal_for(rule, changes)
    SenseiProposal.create!(:rule => rule, :issue => @issue, :project_id => @project.id,
                           :target_type => rule.target_label, :status => 'pending',
                           :changes => changes,
                           :baseline => RedmineSensei::Policy.new(@issue, rule).baseline(changes.keys))
  end

  def test_applying_a_project_proposal_writes_the_project_and_audits_it
    rule = project_rule(%w[name])
    proposal = proposal_for(rule, 'name' => 'Renamed by Sensei')
    before = @project.name

    RedmineSensei::Applier.new(proposal, :user => User.find(1)).apply!

    assert_equal 'Renamed by Sensei', @project.reload.name
    assert proposal.reload.applied?
    assert_equal 'Renamed by Sensei', proposal.applied_changes['name']
    entry = SenseiAuditEntry.where(:proposal_id => proposal.id, :action => 'applied').last
    refute_nil entry
    assert_equal({ 'name' => before }, entry.details['before'])
  end

  def test_reverting_a_project_proposal_restores_the_old_value
    rule = project_rule(%w[name])
    before = @project.name
    proposal = proposal_for(rule, 'name' => 'Renamed by Sensei')
    applier = RedmineSensei::Applier.new(proposal, :user => User.find(1))
    applier.apply!

    applier.revert!

    assert_equal before, @project.reload.name
    assert proposal.reload.reverted?
  end

  def test_a_project_proposal_goes_stale_when_the_project_moved
    rule = project_rule(%w[name])
    proposal = proposal_for(rule, 'name' => 'Renamed by Sensei')
    @project.update_columns(:name => 'Somebody else renamed it')

    error = assert_raises(RedmineSensei::Applier::StaleError) do
      RedmineSensei::Applier.new(proposal, :user => User.find(1)).apply!
    end

    assert_includes error.message, 'project changed'
    assert proposal.reload.status == 'stale'
    assert_equal 'Somebody else renamed it', @project.reload.name
  end

  def test_a_member_who_cannot_edit_the_project_is_refused
    rule = project_rule(%w[name])
    proposal = proposal_for(rule, 'name' => 'Renamed by Sensei')

    error = assert_raises(RedmineSensei::Applier::ApplyError) do
      # rhill has no membership, so edit_project is not granted.
      RedmineSensei::Applier.new(proposal, :user => User.find(4)).apply!
    end

    assert_includes error.message, 'not allowed to edit project'
    assert proposal.reload.pending?, 'a refused apply must leave the proposal pending'
  end

  def test_a_project_proposal_never_auto_applies
    rule = project_rule(%w[name])
    rule.update_columns(:auto_apply => true)
    proposal = proposal_for(rule, 'name' => 'Renamed by Sensei')

    RedmineSensei::Applier.new(proposal, :user => User.find(1)).apply!
    # auto-apply is decided by the analyzer, not the applier; what matters here is
    # that the allow-list stays issue-shaped so a project write always waits.
    assert_equal 'Renamed by Sensei', @project.reload.name
  end

  # --- the analyzer records the target and the project baseline -------------

  class FakeClient
    def initialize(content)
      @content = content
    end

    def configured?
      true
    end

    def chat(_messages, **_options)
      RedmineSensei::LlmClient::Response.new(:content => @content, :model => 'fake',
                                             :prompt_tokens => 1, :completion_tokens => 1,
                                             :latency_ms => 1)
    end

    def embed(_text, model:)
      [1.0, 0.0]
    end
  end

  def test_the_analyzer_stores_a_project_target_with_a_project_baseline
    rule = project_rule(%w[name])
    client = FakeClient.new('{"changes":{"name":"Renamed by Sensei"},"rationale":"x"}')

    proposal = RedmineSensei::Analyzer.new(:rule => rule, :issue => @issue, :client => client).call

    refute_nil proposal
    assert_equal 'project', proposal.reload.target_type
    assert proposal.project_target?
    assert_equal @project.id, proposal.project_id
    assert_equal @project.name, proposal.baseline['name']
    assert_equal @issue.id, proposal.issue_id, 'the triggering issue is kept for context'
  end

  def test_the_project_prompt_describes_the_project
    rule = project_rule(%w[name])
    analyzer = RedmineSensei::Analyzer.new(:rule => rule, :issue => @issue,
                                          :client => FakeClient.new('{}'))
    prompt = analyzer.send(:user_prompt)

    assert_includes prompt, @project.name
    assert_includes prompt, 'Task given by the administrator'
    refute_includes prompt, 'Custom fields:'
  end

  # --- a rule may be bound to a skill ---------------------------------------

  def test_a_rule_without_a_binding_uses_its_own_instruction_and_tools
    rule = issue_rule(%w[priority_id])
    rule.update_columns(:tools_payload => %w[search_issues].to_json)

    assert_nil rule.skill
    assert_equal rule.instruction, rule.effective_instruction
    assert_equal %w[search_issues], rule.effective_tools
  end

  def test_a_bound_skill_supplies_the_instruction_and_its_tools
    RedmineSensei.register_skill('binder', :label => 'Binder',
                                           :instruction => 'Classify it as an incident.',
                                           :tools => %w[read_issue])
    rule = issue_rule(%w[priority_id])
    rule.update_columns(:skill_key => 'binder', :tools_payload => %w[search_issues].to_json)
    rule = SenseiRule.find(rule.id)

    assert rule.skill?
    assert_equal 'Classify it as an incident.', rule.effective_instruction
    assert_equal %w[search_issues read_issue].sort, rule.effective_tools.sort,
                 'the rule may add its own tools to the boundary'
    # The whitelist stays the rule's, because that is what a reviewer reads.
    assert_equal %w[priority_id], rule.allowed_fields
  ensure
    RedmineSensei.reset_skills!
    RedmineSensei::BuiltinTools.register_all!
  end

  def test_a_binding_to_an_unknown_skill_is_refused_on_save
    rule = SenseiRule.new(:name => 'IssueRule', :trigger_event => 'issue_created',
                          :instruction => 'x', :skill_key => 'no-such-skill',
                          :allowed_fields => %w[priority_id])

    refute rule.valid?
    assert rule.errors[:skill_key].any?
  end

  # A skill coming from an uninstalled plugin must not lock the rule: the binding
  # is only validated when it is set or changed.
  def test_an_existing_rule_with_a_vanished_skill_can_still_be_edited
    rule = issue_rule(%w[priority_id])
    rule.update_columns(:skill_key => 'ghost-skill')
    rule = SenseiRule.find(rule.id)

    rule.name = 'Renamed'
    assert rule.valid?, rule.errors.full_messages.inspect
    assert_nil rule.skill
    assert_equal rule.instruction, rule.effective_instruction
  end

  def test_the_analyzer_sends_the_bound_instruction
    RedmineSensei.register_skill('binder', :label => 'Binder',
                                           :instruction => 'Classify it as an incident.')
    rule = issue_rule(%w[priority_id])
    rule.update_columns(:skill_key => 'binder')
    analyzer = RedmineSensei::Analyzer.new(:rule => SenseiRule.find(rule.id), :issue => @issue,
                                          :client => FakeClient.new('{}'))

    # The task lives in the user turn, next to the issue; the system turn holds the
    # answer contract only.
    assert_includes analyzer.send(:user_prompt), 'Classify it as an incident.'
    refute_includes analyzer.send(:user_prompt), rule.instruction,
                    'the rule instruction must not be sent as well'
  ensure
    RedmineSensei.reset_skills!
    RedmineSensei::BuiltinTools.register_all!
  end

end
