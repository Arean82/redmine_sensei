# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiProjectBudgetsControllerTest < ActionController::TestCase
  tests SenseiProjectBudgetsController

  def setup
    @project = Project.find(1)
    @project.enabled_module_names = (@project.enabled_module_names + ['sensei']).uniq
    @project.save!
    @request.session[:user_id] = 1
    SenseiProjectBudget.delete_all
  end

  def teardown
    SenseiProjectBudget.delete_all
  end

  def test_the_page_renders_for_an_allowed_user
    get :show, :params => { :project_id => @project.identifier }

    assert_response :success
    assert_select 'input[name="sensei_project_budget[daily_call_limit]"]'
    assert_select 'input[name="sensei_project_budget[daily_token_limit]"]'
  end

  def test_saving_a_limit_persists_it
    patch :update, :params => { :project_id => @project.identifier,
                                :sensei_project_budget => { :daily_call_limit => '7',
                                                            :daily_token_limit => '900' } }

    assert_response :redirect
    budget = SenseiProjectBudget.for(@project)
    assert_equal 7, budget.daily_call_limit
    assert_equal 900, budget.daily_token_limit
  end

  def test_saving_twice_updates_the_same_row
    patch :update, :params => { :project_id => @project.identifier,
                                :sensei_project_budget => { :daily_call_limit => '7' } }
    patch :update, :params => { :project_id => @project.identifier,
                                :sensei_project_budget => { :daily_call_limit => '9' } }

    assert_equal 1, SenseiProjectBudget.where(:project_id => @project.id).count
    assert_equal 9, SenseiProjectBudget.for(@project).daily_call_limit
  end

  def test_a_negative_limit_is_refused
    patch :update, :params => { :project_id => @project.identifier,
                                :sensei_project_budget => { :daily_call_limit => '-1' } }

    assert_response :success
    assert_nil SenseiProjectBudget.for(@project)
  end

  def test_an_anonymous_request_is_refused
    @request.session[:user_id] = nil
    get :show, :params => { :project_id => @project.identifier }

    assert_response :redirect
  end
end
