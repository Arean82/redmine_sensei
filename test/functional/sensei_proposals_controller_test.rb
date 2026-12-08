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
    assert_select "tr#sensei-proposal-#{@proposal.id}"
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

  def test_show_renders_the_value_before_the_proposal
    @proposal.update!(:baseline => { 'priority_id' => @issue.priority_id })
    before = IssuePriority.find(@issue.priority_id).name

    get :show, :params => { :id => @proposal.id }

    assert_response :success
    assert_select 'td.sensei-current-value', :text => before
    assert_select 'td.sensei-proposed-value', :text => 'Normal'
  end

  def test_reject_stores_a_reason
    post :reject, :params => { :id => @proposal.id, :reason => 'wrong_value', :note => 'too high' }

    assert_equal 'rejected', @proposal.reload.status
    assert_equal 'wrong_value', @proposal.rejection_reason
    audit = SenseiAuditEntry.where(:proposal_id => @proposal.id, :action => 'rejected').last
    assert_equal 'wrong_value', audit.details['reason']
  end

  def test_reject_refuses_an_unknown_reason
    post :reject, :params => { :id => @proposal.id, :reason => 'because' }

    assert_equal 'pending', @proposal.reload.status
    assert_nil @proposal.rejection_reason
  end

  def test_bulk_reject_stores_the_reason
    post :bulk, :params => { :ids => [@proposal.id], :operation => 'reject', :reason => 'not_needed' }

    assert_equal 'not_needed', @proposal.reload.rejection_reason
  end

  def test_revert_restores_the_issue
    original = @issue.priority_id
    post :approve, :params => { :id => @proposal.id }
    post :revert, :params => { :id => @proposal.id }
    assert_equal original, @issue.reload.priority_id
    assert_equal 'reverted', @proposal.reload.status
  end

  def test_a_proposal_can_be_rejected_on_an_issue_the_user_cannot_edit
    @proposal.update!(:status => 'pending')
    @issue.update_column(:status_id, IssueStatus.find_by(:is_closed => true)&.id || @issue.status_id)
    @issue.reload
    stub_editable(false)

    post :reject, :params => { :id => @proposal.id, :note => 'not needed' }

    assert_equal 'rejected', @proposal.reload.status
  ensure
    Issue.any_instance.unstub(:editable?)
  end

  def stub_editable(value)
    Issue.any_instance.stubs(:editable?).returns(value)
  end

  def test_bulk_approves_several_proposals_and_reports_the_count
    other_issue = Issue.find(2)
    second = SenseiProposal.create!(:rule => @rule, :issue => other_issue,
                                    :project_id => other_issue.project_id,
                                    :status => 'pending', :changes => { 'priority_id' => 6 },
                                    :baseline => { 'priority_id' => other_issue.priority_id })

    post :bulk, :params => { :ids => [@proposal.id, second.id], :operation => 'approve' }

    assert_response :redirect
    assert_equal 'applied', @proposal.reload.status
    assert_equal 'applied', second.reload.status
  end

  def test_bulk_revert_restores_every_selected_proposal
    original = @issue.priority_id
    post :approve, :params => { :id => @proposal.id }
    assert_equal 'applied', @proposal.reload.status

    post :bulk, :params => { :ids => [@proposal.id], :operation => 'revert' }

    assert_response :redirect
    assert_equal original, @issue.reload.priority_id
    assert_equal 'reverted', @proposal.reload.status
  end

  def test_bulk_revert_refuses_a_proposal_that_was_never_applied
    post :bulk, :params => { :ids => [@proposal.id], :operation => 'revert' }

    assert_not_equal 'reverted', @proposal.reload.status
  end

  def test_bulk_reports_a_failure_without_stopping_the_others
    other = Issue.find(2)
    # A baseline that does not match the issue makes this one stale on apply.
    stale = SenseiProposal.create!(:rule => @rule, :issue => other,
                                   :project_id => other.project_id, :status => 'pending',
                                   :changes => { 'priority_id' => 7 },
                                   :baseline => { 'priority_id' => 999 })

    post :bulk, :params => { :ids => [stale.id, @proposal.id], :operation => 'approve' }

    assert_equal 'stale', stale.reload.status
    assert_equal 'applied', @proposal.reload.status
  end

  def test_bulk_rejects_selected_proposals
    post :bulk, :params => { :ids => [@proposal.id], :operation => 'reject' }

    assert_equal 'rejected', @proposal.reload.status
  end

  def test_bulk_with_nothing_selected_returns_an_error
    post :bulk, :params => { :ids => [], :operation => 'approve' }, :format => :json

    assert_response :unprocessable_entity
  end

  def test_bulk_with_an_unknown_operation_returns_an_error
    post :bulk, :params => { :ids => [@proposal.id], :operation => 'delete' }, :format => :json

    assert_response :unprocessable_entity
  end

  def test_bulk_json_reports_done_and_failed
    # A JSON request is an API call: it authenticates with a key, not the session.
    previous = Setting.rest_api_enabled?
    Setting.rest_api_enabled = '1'
    post :bulk, :params => { :ids => [@proposal.id], :operation => 'approve',
                             :key => User.find(1).api_key }, :format => :json
    Setting.rest_api_enabled = previous

    assert_response :success
    body = JSON.parse(@response.body)
    assert_equal [@proposal.id], body['done']
    assert_empty body['failed']
  end

  def test_json_carries_the_rejection_reason_once_rejected
    previous = Setting.rest_api_enabled?
    Setting.rest_api_enabled = '1'

    get :show, :params => { :id => @proposal.id, :key => User.find(1).api_key },
               :format => :json
    assert_response :success
    assert_nil JSON.parse(@response.body)['rejection_reason']

    post :reject, :params => { :id => @proposal.id, :reason => 'hallucinated',
                               :key => User.find(1).api_key }, :format => :json
    assert_response :success
    assert_equal 'hallucinated', JSON.parse(@response.body)['rejection_reason']

    get :show, :params => { :id => @proposal.id, :key => User.find(1).api_key },
               :format => :json
    assert_equal 'hallucinated', JSON.parse(@response.body)['rejection_reason']
  ensure
    Setting.rest_api_enabled = previous
  end

  def test_index_loads_the_plugin_assets
    get :index
    assert_response :success
    assert_equal 2, @response.body.scan('plugin_assets/redmine_sensei/redmine_sensei').size
  end

  def test_index_offers_a_bulk_form
    get :index

    assert_response :success
    assert_includes @response.body, 'sensei-bulk-form'
    assert_includes @response.body, I18n.t(:button_sensei_apply_selected)
  end

  def test_approve_reports_a_stale_proposal
    @issue.update!(:priority_id => 6)
    post :approve, :params => { :id => @proposal.id }
    assert_response :redirect
    assert_equal 'stale', @proposal.reload.status
    assert_equal 6, @issue.reload.priority_id
  end
end
