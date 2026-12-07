# frozen_string_literal: true

require 'json'

# JSON-RPC 2.0 endpoint exposing the proposal workflow to MCP clients.
#
# Deliberately small: four tools over the same services the UI uses, so an
# assistant cannot do anything a reviewer could not do. Authentication is
# Redmine's own API key and every tool checks the caller's project permission.
class SenseiMcpController < ApplicationController
  PROTOCOL_VERSION = '2025-06-18'
  MAX_LISTED = 100

  accept_api_auth :handle
  skip_before_action :check_if_login_required
  before_action :require_mcp_user
  before_action :require_mcp_enabled

  def handle
    return head(:method_not_allowed, 'Allow' => 'POST') unless request.post?

    message = JSON.parse(request.raw_post) rescue nil
    unless message.is_a?(Hash) && message['jsonrpc'] == '2.0' && message['method'].is_a?(String)
      return render :json => rpc_error(nil, -32600, 'Invalid Request'), :status => :bad_request
    end
    # Notifications carry no id and expect no answer.
    return head(:accepted) unless message.key?('id')

    render :json => dispatch_rpc(message['id'], message['method'], message['params'] || {})
  rescue StandardError => e
    Rails.logger.error("redmine_sensei: mcp failed: #{e.class}: #{e.message}")
    render :json => rpc_error(message.is_a?(Hash) ? message['id'] : nil, -32603, e.message),
           :status => :internal_server_error
  end

  private

  # Not named `dispatch`: that is ActionController's own private entry point.
  def dispatch_rpc(id, method, params)
    case method
    when 'initialize'
      rpc_result(id,
                 :protocolVersion => PROTOCOL_VERSION,
                 :capabilities => { :tools => {} },
                 :serverInfo => { :name => 'redmine_sensei', :version => RedmineSensei::VERSION })
    when 'ping'
      rpc_result(id, {})
    when 'tools/list'
      rpc_result(id, :tools => tools)
    when 'tools/call'
      call_tool(id, params['name'].to_s, params['arguments'] || {})
    else
      rpc_error(id, -32601, "Method not found: #{method}")
    end
  end

  def tools
    [
      { :name => 'list_proposals',
        :description => 'List Sensei proposals the caller may see.',
        :inputSchema => { :type => 'object',
                          :properties => { :status => { :type => 'string',
                                                        :enum => SenseiProposal::STATUSES + ['all'] } } } },
      { :name => 'get_proposal',
        :description => 'Read one proposal with its audit trail.',
        :inputSchema => { :type => 'object', :properties => { :id => { :type => 'integer' } },
                          :required => ['id'] } },
      { :name => 'approve_proposal',
        :description => 'Apply a pending proposal as the authenticated user.',
        :inputSchema => { :type => 'object', :properties => { :id => { :type => 'integer' },
                                                              :note => { :type => 'string' } },
                          :required => ['id'] } },
      { :name => 'reject_proposal',
        :description => 'Reject a pending proposal.',
        :inputSchema => { :type => 'object',
                          :properties => { :id => { :type => 'integer' },
                                           :reason => { :type => 'string',
                                                        :enum => SenseiProposal::REJECTION_REASONS },
                                           :note => { :type => 'string' } },
                          :required => ['id'] } }
    ]
  end

  def call_tool(id, name, arguments)
    case name
    when 'list_proposals' then tool_content(id, list_proposals(arguments))
    when 'get_proposal' then tool_content(id, get_proposal(arguments))
    when 'approve_proposal' then tool_content(id, approve_proposal(arguments))
    when 'reject_proposal' then tool_content(id, reject_proposal(arguments))
    else rpc_error(id, -32602, "Unknown tool: #{name}")
    end
  rescue RedmineSensei::Applier::Error, ActiveRecord::RecordInvalid => e
    rpc_error(id, -32000, e.message)
  end

  def tool_content(id, payload)
    rpc_result(id, :content => [{ :type => 'text', :text => payload.to_json }],
                   :isError => false)
  end

  # ---- tools ---------------------------------------------------------------

  # The project filter is applied in SQL, before the cap, for two reasons: the cap
  # then counts rows the caller may actually see, and `summarize` needs
  # `proposal.project` nowhere, so preloading it per row is not worth a query.
  #
  # Filtering after the fetch instead would answer with fewer than 100 rows — or
  # none — for a user who belongs to only some of the projects, and it cost one
  # `allowed_to?` call per proposal plus the N+1 on `issue.project` that
  # `summarize` never reads.
  def list_proposals(arguments)
    status = arguments['status'].to_s
    allowed = Project.allowed_to_condition(User.current, :view_sensei_proposals)
    scope = SenseiProposal.newest_first
                          .includes(:issue)
                          .includes(:rule)
                          .where(:project_id => Project.where(allowed).select(:id))
    scope = scope.where(:status => status) if SenseiProposal::STATUSES.include?(status)

    { :proposals => scope.limit(MAX_LISTED).map { |proposal| summarize(proposal) } }
  end

  def get_proposal(arguments)
    proposal = find_visible!(arguments['id'])
    { :proposal => summarize(proposal).merge(:audit => audit(proposal)) }
  end

  def approve_proposal(arguments)
    proposal = find_visible!(arguments['id'])
    unless User.current.allowed_to?(:review_sensei_proposals, proposal.project)
      raise RedmineSensei::Applier::Error, 'not allowed to review this proposal'
    end

    RedmineSensei::Applier.new(proposal, :user => User.current, :note => arguments['note']).apply!
    { :proposal => summarize(proposal.reload) }
  end

  def reject_proposal(arguments)
    proposal = find_visible!(arguments['id'])
    unless User.current.allowed_to?(:review_sensei_proposals, proposal.project)
      raise RedmineSensei::Applier::Error, 'not allowed to review this proposal'
    end
    raise RedmineSensei::Applier::Error, 'only a pending proposal can be rejected' unless proposal.pending?

    reason = arguments['reason'].to_s
    if reason.present? && !SenseiProposal::REJECTION_REASONS.include?(reason)
      raise RedmineSensei::Applier::Error, "unknown rejection reason: #{reason}"
    end

    proposal.update!(:status => 'rejected', :reviewed_by_id => User.current.id,
                     :rejection_reason => reason.presence)
    SenseiAuditEntry.record(:rejected, :proposal => proposal, :user => User.current,
                                       :details => { :note => arguments['note'].to_s,
                                                     :reason => reason })
    { :proposal => summarize(proposal.reload) }
  end

  # ---- helpers -------------------------------------------------------------

  def find_visible!(raw_id)
    proposal = SenseiProposal.find_by(:id => raw_id.to_i)
    raise RedmineSensei::Applier::Error, "proposal not found: #{raw_id}" if proposal.nil?
    unless User.current.allowed_to?(:view_sensei_proposals, proposal.project)
      raise RedmineSensei::Applier::Error, 'not allowed to view this proposal'
    end

    proposal
  end

  def summarize(proposal)
    { :id => proposal.id, :issue_id => proposal.issue_id, :project_id => proposal.project_id,
      :status => proposal.status, :changes => proposal.changes, :rationale => proposal.rationale,
      :rule => proposal.rule&.name, :rejection_reason => proposal.rejection_reason,
      :created_at => proposal.created_at }
  end

  def audit(proposal)
    SenseiAuditEntry.where(:proposal_id => proposal.id).newest_first.map do |entry|
      { :action => entry.action, :user_id => entry.user_id, :details => entry.details,
        :created_at => entry.created_at }
    end
  end

  # The login filter is skipped so that a missing key is answered with JSON
  # rather than a redirect to the HTML login page, but an anonymous caller is
  # still refused: every tool acts as a person.
  def require_mcp_user
    return if User.current.logged?

    render :json => rpc_error(nil, -32000, 'authentication required'),
           :status => :unauthorized
  end

  def require_mcp_enabled
    return if RedmineSensei.mcp_enabled?

    render :json => rpc_error(nil, -32000, 'MCP is disabled in the plugin settings'),
           :status => :service_unavailable
  end

  def rpc_result(id, result)
    { :jsonrpc => '2.0', :id => id, :result => result }
  end

  def rpc_error(id, code, message)
    { :jsonrpc => '2.0', :id => id, :error => { :code => code, :message => message } }
  end
end
