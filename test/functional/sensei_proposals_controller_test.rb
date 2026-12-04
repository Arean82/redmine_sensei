# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiProposalsControllerTest < ActionController::TestCase
  def setup
    @request.session[:user_id] = 1
    @issue = Issue.find(1)
    @project = @issue.project
    @project.enabled_module_names = (@project.enabled_module_names + ['sensei']).uniq
    @project.save!
    @rule = SenseiRule.create!(
      :name => 'Triage',
      :trigger_event => 'issue_updated',
      :instruction => 'Keep the issue tidy.',
      :allowed_fields => %w[priority_id]
    )
    @proposal = SenseiProposal.create!(
      :rule => @rule,
      :issue => @issue,
      :project_id => @issue.project_id,
      :status => 'pending',
      :changes => { 'priority_id' => 5 },
      :baseline => { 'priority_id' => @issue.priority_id }
    )
  end

  def test_index_renders_for_admin
    get :index
    assert_response :success
    assert_not_nil assigns(:proposals)
  end

  def test_index_is_denied_to_anonymous
    @request.session[:user_id] = nil
    get :index
    assert_response :redirect
  end

  def test_show_renders_a_proposal
    get :show, :params => { :id => @proposal.id }
    assert_response :success
  end

  def test_approve_applies_the_proposal
    post :approve, :params => { :id => @proposal.id }
    assert_response :redirect
    assert_equal 'applied', @proposal.reload.status
    assert_equal 5, @issue.reload.priority_id
  end

  def test_reject_marks_the_proposal_rejected
    post :reject, :params => { :id => @proposal.id, :note => 'not needed' }
    assert_equal 'rejected', @proposal.reload.status
    assert_equal 1, SenseiAuditEntry.where(:proposal_id => @proposal.id, :action => 'rejected').count
  end

  def test_revert_restores_the_issue
    original = @issue.priority_id
    post :approve, :params => { :id => @proposal.id }
    post :revert, :params => { :id => @proposal.id }
    assert_equal original, @issue.reload.priority_id
    assert_equal 'reverted', @proposal.reload.status
  end

  def test_approve_reports_a_stale_proposal
    @issue.update!(:priority_id => 6)
    post :approve, :params => { :id => @proposal.id }
    assert_response :redirect
    assert_equal 'stale', @proposal.reload.status
    assert_equal 6, @issue.reload.priority_id
  end
end
