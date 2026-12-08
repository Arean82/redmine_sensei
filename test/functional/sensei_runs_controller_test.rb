# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiRunsControllerTest < ActionController::TestCase
  def setup
    @request.session[:user_id] = 1
    @issue = Issue.find(1)
    @rule = SenseiRule.create!(:name => 'Triage', :trigger_event => 'issue_updated',
                               :instruction => 'x', :allowed_fields => %w[priority_id])
    SenseiRun.create!(:rule => @rule, :issue => @issue, :status => 'failed',
                      :error_message => 'provider returned HTTP 500')
  end

  def test_the_archived_prompt_is_shown_only_when_it_was_stored
    get :index
    assert_select 'details.sensei-prompt', 0

    SenseiRun.where(:rule_id => @rule.id).update_all(:prompt_text => '[["user","hi"]]')
    get :index
    assert_select 'details.sensei-prompt', 1
    assert_select 'details.sensei-prompt pre'
  end

  def test_index_renders_for_admin
    get :index
    assert_response :success
    assert_includes @response.body, 'provider returned HTTP 500'
  end

  def test_index_filters_by_status
    get :index, :params => { :status => 'succeeded' }
    assert_response :success
    assert_not_includes @response.body, 'provider returned HTTP 500'
  end

  def test_index_filters_by_rule
    get :index, :params => { :rule_id => @rule.id }
    assert_response :success
    assert_includes @response.body, @rule.name
  end

  def test_index_shows_per_field_decisions
    SenseiRun.where(:rule_id => @rule.id).delete_all
    SenseiRun.create!(:rule => @rule, :issue => @issue, :status => 'skipped',
                      :error_message => 'priority_id: priority 99999 does not exist',
                      :details => { :errors => [{ 'field' => 'priority_id',
                                                  'message' => 'priority 99999 does not exist' }] })

    get :index

    assert_response :success
    assert_includes @response.body, 'sensei-decision-refused'
    assert_includes @response.body, 'priority 99999 does not exist'
  end

  def test_anonymous_is_redirected
    @request.session[:user_id] = nil
    get :index
    assert_response :redirect
  end
end
