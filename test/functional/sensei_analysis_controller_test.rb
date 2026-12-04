# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiAnalysisControllerTest < ActionController::TestCase
  def setup
    @previous_rest_api = Setting.rest_api_enabled?
    Setting.rest_api_enabled = '1'
    @request.session[:user_id] = 1
    @issue = Issue.find(1)
    @project = @issue.project
    @project.enabled_module_names = (@project.enabled_module_names + ['sensei']).uniq
    @project.save!
  end

  def teardown
    Setting['plugin_redmine_sensei'] = {}
    Setting.rest_api_enabled = @previous_rest_api ? '1' : '0'
  end

  # API requests authenticate with the user's API key, not the session: Redmine
  # treats a JSON request as an API call and ignores the session for it.
  def post_analyze(format = :json)
    params = { :project_id => @project.id, :issue_id => @issue.id }
    params[:key] = User.find(1).api_key if format == :json
    post :create, :params => params, :format => format
  end

  def test_reports_that_sensei_is_disabled
    Setting['plugin_redmine_sensei'] = { 'enabled' => '0' }

    post_analyze

    assert_response :unprocessable_entity
    assert_includes @response.body, 'disabled'
  end

  def test_reports_when_no_rule_applies
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1' }

    post_analyze

    assert_response :unprocessable_entity
    assert_includes @response.body, 'no enabled Sensei rule'
  end

  def test_html_request_redirects_to_the_issue
    Setting['plugin_redmine_sensei'] = { 'enabled' => '0' }

    post_analyze(:html)

    assert_response :redirect
    assert_match %r{/issues/#{@issue.id}}, @response.location
  end

  def test_anonymous_is_denied
    @request.session[:user_id] = nil
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1' }

    post_analyze(:html)

    assert_response :redirect
  end
end
