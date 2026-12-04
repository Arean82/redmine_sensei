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

  def test_anonymous_is_redirected
    @request.session[:user_id] = nil
    get :index
    assert_response :redirect
  end
end
