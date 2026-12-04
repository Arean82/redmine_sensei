# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiPrunerTest < ActiveSupport::TestCase
  def setup
    @issue = Issue.find(1)
    @rule = SenseiRule.create!(:name => 'Triage', :trigger_event => 'issue_updated',
                               :instruction => 'x', :allowed_fields => %w[priority_id])
  end

  def run_at(time)
    run = SenseiRun.create!(:rule => @rule, :issue => @issue, :status => 'succeeded')
    run.update_column(:created_at, time)
    run
  end

  def proposal_at(status, time)
    proposal = SenseiProposal.create!(
      :rule => @rule, :issue => @issue, :project_id => @issue.project_id,
      :status => status, :changes => { 'priority_id' => 5 }, :baseline => {}
    )
    proposal.update_column(:created_at, time)
    proposal
  end

  def test_deletes_only_expired_runs_and_never_applied_proposals
    old_run = run_at(60.days.ago)
    recent_run = run_at(1.day.ago)
    old_rejected = proposal_at('rejected', 60.days.ago)
    old_stale = proposal_at('stale', 60.days.ago)
    old_applied = proposal_at('applied', 60.days.ago)
    recent_rejected = proposal_at('rejected', 1.day.ago)
    SenseiAuditEntry.record(:rejected, :proposal => old_rejected, :details => {})
    SenseiAuditEntry.record(:applied, :proposal => old_applied, :details => {})

    result = RedmineSensei::Pruner.new(:days => 30).call

    assert_equal 1, result.runs
    assert_equal 2, result.proposals
    assert_equal 1, result.audit_entries

    assert_nil SenseiRun.find_by(:id => old_run.id)
    assert_nil SenseiProposal.find_by(:id => old_rejected.id)
    assert_nil SenseiProposal.find_by(:id => old_stale.id)
    assert SenseiProposal.find_by(:id => old_applied.id), 'an applied proposal must survive pruning'
    assert SenseiProposal.find_by(:id => recent_rejected.id), 'a recent proposal must survive pruning'
    assert SenseiAuditEntry.where(:proposal_id => old_applied.id).exists?
  end

  def test_keeps_recent_rows
    run_at(1.day.ago)
    proposal_at('rejected', 1.day.ago)

    result = RedmineSensei::Pruner.new(:days => 30).call

    assert_equal 0, result.runs
    assert_equal 0, result.proposals
  end
end
