# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiProposalTest < ActiveSupport::TestCase
  def setup
    @issue = Issue.find(1)
    @rule = SenseiRule.create!(:name => 'Triage', :trigger_event => 'issue_updated',
                               :instruction => 'x', :allowed_fields => %w[priority_id])
  end

  def proposal(reason)
    SenseiProposal.create!(:rule => @rule, :issue => @issue, :project_id => @issue.project_id,
                           :status => 'rejected', :rejection_reason => reason,
                           :changes => {}, :baseline => {})
  end

  def test_accepts_a_known_reason
    assert proposal('wrong_value').persisted?
  end

  def test_refuses_an_unknown_reason
    invalid = SenseiProposal.new(:rule => @rule, :issue => @issue, :project_id => @issue.project_id,
                                 :status => 'rejected', :rejection_reason => 'because')
    assert_not invalid.valid?
  end

  def test_reason_is_optional
    record = SenseiProposal.new(:rule => @rule, :issue => @issue, :project_id => @issue.project_id,
                                :status => 'rejected')
    assert record.valid?
  end

  def test_counts_per_reason_group_the_unspecified_bucket
    proposal('wrong_value')
    proposal(nil)

    counts = SenseiProposal.rejection_reason_counts

    assert_equal 1, counts['wrong_value']
    assert_equal 1, counts['unspecified']
  end

  def test_counts_ignore_rows_outside_the_window
    old = proposal('bad_wording')
    old.update_column(:created_at, 60.days.ago)

    assert_not SenseiProposal.rejection_reason_counts(:since => 30.days.ago).key?('bad_wording')
  end
end
