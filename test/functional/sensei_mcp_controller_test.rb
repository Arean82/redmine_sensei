# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# Integration, not unit: this endpoint is a real HTTP contract for MCP clients,
# so the route, the API-key authentication and the JSON-RPC framing are part of
# what has to be proven.
class SenseiMcpTest < Redmine::IntegrationTest
  def setup
    super
    @previous_rest_api = Setting.rest_api_enabled?
    Setting.rest_api_enabled = '1'
    Setting['plugin_redmine_sensei'] = { 'mcp_enabled' => '1' }
    Setting.clear_cache

    @issue = Issue.find(1)
    @project = @issue.project
    @project.enabled_module_names = (@project.enabled_module_names + ['sensei']).uniq
    @project.save!
    @rule = SenseiRule.create!(:name => 'Triage', :trigger_event => 'issue_updated',
                               :instruction => 'x', :allowed_fields => %w[priority_id])
    @proposal = SenseiProposal.create!(:rule => @rule, :issue => @issue,
                                       :project_id => @project.id, :status => 'pending',
                                       :changes => { 'priority_id' => 5 },
                                       :baseline => { 'priority_id' => @issue.priority_id })
  end

  def teardown
    Setting.rest_api_enabled = @previous_rest_api ? '1' : '0'
    Setting['plugin_redmine_sensei'] = {}
    Setting.clear_cache
    super
  end

  def api_key
    User.find(1).api_key
  end

  def rpc(method, params = {}, id = 1)
    post '/sensei_mcp',
         :params => { :jsonrpc => '2.0', :id => id, :method => method, :params => params }.to_json,
         :headers => { 'CONTENT_TYPE' => 'application/json',
                       'X-Redmine-API-Key' => api_key }

    @response.body.empty? ? {} : JSON.parse(@response.body)
  end

  def call_tool(name, arguments = {})
    rpc('tools/call', { :name => name, :arguments => arguments })
  end

  def tool_payload(body)
    JSON.parse(body['result']['content'].first['text'])
  end

  def test_initialize_reports_the_server
    body = rpc('initialize')

    assert_equal '2.0', body['jsonrpc']
    assert_equal 'redmine_sensei', body['result']['serverInfo']['name']
    assert_equal RedmineSensei::VERSION, body['result']['serverInfo']['version']
  end

  def test_tools_list_exposes_the_four_tools
    names = rpc('tools/list')['result']['tools'].map { |tool| tool['name'] }

    assert_equal %w[approve_proposal get_proposal list_proposals reject_proposal], names.sort
  end

  def test_list_proposals_returns_visible_rows
    payload = tool_payload(call_tool('list_proposals', :status => 'pending'))

    assert_equal 1, payload['proposals'].size
    assert_equal @proposal.id, payload['proposals'].first['id']
  end

  def test_get_proposal_includes_the_audit_trail
    payload = tool_payload(call_tool('get_proposal', :id => @proposal.id))

    assert_equal({ 'priority_id' => 5 }, payload['proposal']['changes'])
    assert payload['proposal'].key?('audit')
  end

  def test_approve_proposal_applies_the_change
    tool_payload(call_tool('approve_proposal', :id => @proposal.id))

    assert_equal 'applied', @proposal.reload.status
    assert_equal 5, @issue.reload.priority_id
  end

  def test_reject_proposal_stores_the_reason
    tool_payload(call_tool('reject_proposal', :id => @proposal.id, :reason => 'wrong_value'))

    assert_equal 'rejected', @proposal.reload.status
    assert_equal 'wrong_value', @proposal.rejection_reason
  end

  def test_reject_proposal_refuses_an_unknown_reason
    body = call_tool('reject_proposal', :id => @proposal.id, :reason => 'because')

    assert_equal(-32000, body['error']['code'])
    assert_equal 'pending', @proposal.reload.status
  end

  def test_unknown_tool_is_reported
    assert_equal(-32602, call_tool('delete_everything')['error']['code'])
  end

  def test_unknown_method_is_reported
    assert_equal(-32601, rpc('nope')['error']['code'])
  end

  def test_malformed_request_is_refused
    post '/sensei_mcp', :params => 'not json',
         :headers => { 'CONTENT_TYPE' => 'application/json',
                       'X-Redmine-API-Key' => api_key }

    assert_response :bad_request
  end

  def test_endpoint_is_disabled_unless_enabled_in_settings
    Setting['plugin_redmine_sensei'] = { 'mcp_enabled' => '0' }
    Setting.clear_cache

    rpc('initialize')

    assert_response :service_unavailable
  end

  def test_call_without_a_key_is_refused
    post '/sensei_mcp',
         :params => { :jsonrpc => '2.0', :id => 1, :method => 'tools/list' }.to_json,
         :headers => { 'CONTENT_TYPE' => 'application/json' }

    assert_includes [401, 403], @response.status
  end

  # The project filter runs in SQL before the cap, so a proposal in a project the
  # caller cannot review never reaches the answer — and never costs a row of the
  # 100. Before the fix this was a per-row `allowed_to?` after the fetch.
  def test_list_proposals_skips_a_project_the_caller_cannot_review
    other = Project.where.not(:id => @project.id).first
    skip 'the fixtures have only one project' if other.nil?

    other.update_columns(:status => Project::STATUS_ARCHIVED)
    hidden = SenseiProposal.create!(:rule => @rule, :issue => @issue,
                                    :project_id => other.id, :status => 'pending',
                                    :changes => { 'priority_id' => 5 }, :baseline => {})

    payload = tool_payload(call_tool('list_proposals', :status => 'pending'))

    refute_includes payload['proposals'].map { |row| row['id'] }, hidden.id
    assert_includes payload['proposals'].map { |row| row['id'] }, @proposal.id
  ensure
    hidden&.destroy
    other&.update_columns(:status => Project::STATUS_ACTIVE)
  end

  def test_list_proposals_returns_at_most_the_cap
    stub_const(SenseiMcpController, :MAX_LISTED, 1) do
      payload = tool_payload(call_tool('list_proposals'))
      assert_operator payload['proposals'].size, :<=, 1
    end
  end

end
