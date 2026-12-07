# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# The JSON API is the integration surface for scripts and other systems, so it
# is exercised through the real API-key path, not the session.
class SenseiProposalsApiTest < ActionController::TestCase
  tests SenseiProposalsController

  def setup
    @previous_rest_api = Setting.rest_api_enabled?
    Setting.rest_api_enabled = '1'
    User.current = User.find(1)
    @issue = Issue.find(1)
    @project = @issue.project
    @project.enabled_module_names = (@project.enabled_module_names + ['sensei']).uniq
    @project.save!
    @rule = SenseiRule.create!(:name => 'Triage', :trigger_event => 'issue_updated',
                               :instruction => 'x', :allowed_fields => %w[priority_id])
    @proposal = SenseiProposal.create!(
      :rule => @rule, :issue => @issue, :project_id => @issue.project_id,
      :status => 'pending', :changes => { 'priority_id' => 5 },
      :baseline => { 'priority_id' => @issue.priority_id }
    )
  end

  def teardown
    Setting.rest_api_enabled = @previous_rest_api ? '1' : '0'
    User.current = nil
  end

  def api_key
    User.find(1).api_key
  end

  def test_index_returns_json
    get :index, :params => { :key => api_key }, :format => :json

    assert_response :success
    payload = JSON.parse(@response.body)
    assert payload.is_a?(Array)
    assert_equal @proposal.id, payload.first['id']
    assert_equal 'pending', payload.first['status']
  end

  def test_show_returns_the_proposal_with_its_audit
    get :show, :params => { :id => @proposal.id, :key => api_key }, :format => :json

    assert_response :success
    payload = JSON.parse(@response.body)
    assert_equal({ 'priority_id' => 5 }, payload['changes'])
    assert payload.key?('audit')
  end

  def test_approve_applies_the_change
    post :approve, :params => { :id => @proposal.id, :key => api_key }, :format => :json

    assert_response :success
    assert_equal 'applied', JSON.parse(@response.body)['status']
    assert_equal 5, @issue.reload.priority_id
  end

  def test_approve_returns_conflict_when_the_proposal_is_stale
    @issue.update!(:priority_id => 6)

    post :approve, :params => { :id => @proposal.id, :key => api_key }, :format => :json

    assert_response :conflict
    assert_includes JSON.parse(@response.body)['errors'].first, 'changed'
  end

  def test_reject_marks_the_proposal_rejected
    post :reject, :params => { :id => @proposal.id, :key => api_key, :note => 'no' }, :format => :json

    assert_response :success
    assert_equal 'rejected', JSON.parse(@response.body)['status']
  end

  def test_revert_restores_the_previous_value
    original = @issue.priority_id
    post :approve, :params => { :id => @proposal.id, :key => api_key }, :format => :json
    post :revert, :params => { :id => @proposal.id, :key => api_key }, :format => :json

    assert_response :success
    assert_equal 'reverted', JSON.parse(@response.body)['status']
    assert_equal original, @issue.reload.priority_id
  end

  def test_approve_returns_forbidden_in_dry_run
    Setting['plugin_redmine_sensei'] = { 'dry_run' => '1' }
    Setting.clear_cache
    original = @issue.priority_id

    post :approve, :params => { :id => @proposal.id, :key => api_key }, :format => :json

    assert_response :forbidden
    assert_includes JSON.parse(@response.body)['errors'].first, 'dry run'
    assert_equal original, @issue.reload.priority_id
  ensure
    Setting['plugin_redmine_sensei'] = {}
    Setting.clear_cache
  end

  def test_requires_a_key
    @request.headers['X-Redmine-API-Key'] = nil
    get :index, :format => :json

    assert_response :unauthorized
  end
end
