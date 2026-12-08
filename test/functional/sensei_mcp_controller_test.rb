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

  def rpc(method, params = {}, id = 1, as: nil)
    key = as ? as.api_key : api_key
    post '/sensei_mcp',
         :params => { :jsonrpc => '2.0', :id => id, :method => method, :params => params }.to_json,
         :headers => { 'CONTENT_TYPE' => 'application/json',
                       'X-Redmine-API-Key' => key }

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

  def test_initialize_returns_the_configured_instructions
    Setting['plugin_redmine_sensei'] = { 'mcp_enabled' => '1',
                                        'mcp_instructions' => 'Ask before approving.' }
    Setting.clear_cache

    result = rpc('initialize')['result']

    assert_equal 'Ask before approving.', result['instructions']
  ensure
    Setting['plugin_redmine_sensei'] = { 'mcp_enabled' => '1' }
    Setting.clear_cache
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


  def test_initialize_advertises_resources
    assert rpc('initialize')['result']['capabilities'].key?('resources')
  end

  # Discovery was the missing half: read worked, list answered [].
  def test_resources_list_returns_metadata_for_visible_attachments
    payload = rpc('resources/list')['result']['resources']
    ids = payload.map { |row| row['uri'] }

    assert payload.any?, 'a visible attachment must be discoverable'
    assert payload.all? { |row| row['uri'].start_with?('sensei://issues/') }
    assert payload.all? { |row| row['name'].present? && row['mimeType'].present? }
    assert payload.all? { |row| row['description'].present? }, 'size is shown as metadata'
    refute payload.any? { |row| row.key?('blob') }, 'listing must not carry file bytes'
    assert_equal ids.uniq, ids
  end

  # dlopper is a member of project 1 only, and issue 14 (project 3) is private and
  # written by somebody else, so its attachments must not be mentioned at all.
  def test_resources_list_omits_attachments_on_an_invisible_issue
    hidden = Attachment.where(:container_type => 'Issue').joins("INNER JOIN issues ON issues.id = attachments.container_id").where(:issues => { :project_id => 3 }).first
    skip 'no project 3 attachment fixture' if hidden.nil?

    member = User.find(3)
    visible = rpc('resources/list', {}, 1, :as => member)['result']['resources'].map { |row| row['uri'] }
    everything = rpc('resources/list')['result']['resources'].map { |row| row['uri'] }

    assert_includes everything, "sensei://issues/#{hidden.container_id}/attachments/#{hidden.id}",
                    'an administrator sees it, so the fixture is valid'
    refute_includes visible, "sensei://issues/#{hidden.container_id}/attachments/#{hidden.id}",
                    'a non-member must not learn the file exists'
  end

  def test_resources_read_refuses_an_invisible_attachment
    hidden = Attachment.where(:container_type => 'Issue').joins("INNER JOIN issues ON issues.id = attachments.container_id").where(:issues => { :project_id => 3 }).first
    skip 'no project 3 attachment fixture' if hidden.nil?

    error = rpc('resources/read', { :uri => "sensei://issues/#{hidden.container_id}/attachments/#{hidden.id}" },
                1, :as => User.find(3))['error']

    assert_equal(-32602, error['code'])
    assert_equal 'Attachment not found', error['message']
  end

  def test_resources_read_refuses_a_malformed_uri
    %w[sensei://issues/1/attachments sensei://issues/abc/attachments/1
       sensei://issues/1/notes/1 http://example.com/x].each do |uri|
      error = rpc('resources/read', { :uri => uri })['error']

      assert_equal(-32602, error['code'], "expected -32602 for #{uri.inspect}")
    end
  end

  # A row whose file is gone used to escape as -32603 Internal error.
  def test_resources_read_reports_a_missing_file_as_a_bad_parameter
    attachment = Attachment.where(:container_type => 'Issue').first
    skip 'no attachment fixture' if attachment.nil?
    skip 'the fixture file exists on this machine' if File.exist?(attachment.diskfile)

    error = rpc('resources/read', { :uri => "sensei://issues/#{attachment.container_id}/attachments/#{attachment.id}" })['error']

    assert_equal(-32602, error['code'])
    assert_includes error['message'], 'unavailable'
  end

end
