# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiApplierTest < ActiveSupport::TestCase
  def setup
    @admin = User.find(1)
    @issue = Issue.find(1)
    @rule = SenseiRule.create!(
      :name => 'Triage',
      :trigger_event => 'issue_updated',
      :instruction => 'Keep the issue tidy.',
      :allowed_fields => %w[priority_id]
    )
  end

  def proposal_for(changes)
    baseline = changes.keys.each_with_object({}) { |field, memo| memo[field] = @issue.read_attribute(field) }
    SenseiProposal.create!(
      :rule => @rule,
      :issue => @issue,
      :project_id => @issue.project_id,
      :status => 'pending',
      :changes => changes,
      :baseline => baseline
    )
  end

  def test_apply_changes_the_issue_and_records_audit
    proposal = proposal_for('priority_id' => 5)

    RedmineSensei::Applier.new(proposal, :user => @admin).apply!

    assert_equal 'applied', proposal.reload.status
    assert_equal 5, @issue.reload.priority_id
    assert_equal @admin.id, proposal.applied_by_id
    assert SenseiAuditEntry.where(:proposal_id => proposal.id, :action => 'applied').exists?
  end

  def test_apply_is_refused_when_the_issue_moved
    proposal = proposal_for('priority_id' => 5)
    @issue.update!(:priority_id => 6)

    assert_raises(RedmineSensei::Applier::StaleError) do
      RedmineSensei::Applier.new(proposal, :user => @admin).apply!
    end
    assert_equal 'stale', proposal.reload.status
    assert_equal 6, @issue.reload.priority_id
  end

  def test_revert_restores_the_previous_value
    original = @issue.priority_id
    proposal = proposal_for('priority_id' => 5)

    RedmineSensei::Applier.new(proposal, :user => @admin).apply!
    RedmineSensei::Applier.new(proposal, :user => @admin).revert!

    assert_equal 'reverted', proposal.reload.status
    assert_equal original, @issue.reload.priority_id
    assert SenseiAuditEntry.where(:proposal_id => proposal.id, :action => 'reverted').exists?
  end

  def test_revert_is_refused_when_the_issue_moved_again
    proposal = proposal_for('priority_id' => 5)
    RedmineSensei::Applier.new(proposal, :user => @admin).apply!
    @issue.reload.update!(:priority_id => 7)

    assert_raises(RedmineSensei::Applier::StaleError) do
      RedmineSensei::Applier.new(proposal, :user => @admin).revert!
    end
  end

  def test_apply_refuses_when_the_user_cannot_edit
    proposal = proposal_for('priority_id' => 5)
    anonymous = User.anonymous

    assert_raises(RedmineSensei::Applier::ApplyError) do
      RedmineSensei::Applier.new(proposal, :user => anonymous).apply!
    end
    assert_equal 'pending', proposal.reload.status
  end

  def test_apply_refuses_a_proposal_that_is_not_pending
    proposal = proposal_for('priority_id' => 5)
    proposal.update!(:status => 'rejected')

    assert_raises(RedmineSensei::Applier::Error) do
      RedmineSensei::Applier.new(proposal, :user => @admin).apply!
    end
  end

  def test_apply_records_a_journal_note
    proposal = proposal_for('priority_id' => 5)
    RedmineSensei::Applier.new(proposal, :user => @admin).apply!

    journal = @issue.reload.journals.last
    assert_equal @admin.id, journal.user_id
    assert_includes journal.notes.to_s, 'Redmine Sensei'
  end
end
