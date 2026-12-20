# frozen_string_literal: true

require 'json'

# JSON-RPC 2.0 endpoint exposing the proposal workflow to MCP clients.
#
# Deliberately small: four tools over the same services the UI uses, so an
# assistant cannot do anything a reviewer could not do. Authentication is
# Redmine's own API key and every tool checks the caller's project permission.
# An optional fifth tool, ai_chat, returns a plain completion; it is absent
# unless mcp_chat_enabled is on and it requires use_sensei_chat.
class SenseiMcpController < ApplicationController
  PROTOCOL_VERSION = '2025-06-18'
  MAX_LISTED = 100
  # Attachment reads are capped: a client asking for a 2 GB file must be told no,
  # not made to wait while the server base64s it into memory.
  MAX_RESOURCE_BYTES = 5 * 1024 * 1024
  MAX_RESOURCES_LISTED = 100

  accept_api_auth :handle
  skip_before_action :check_if_login_required
  before_action :require_mcp_user
  before_action :require_mcp_enabled, :except => [:register, :token]
  # The two OAuth actions cannot depend on a logged-in user: the caller has no
  # session yet, which is the entire point of the grant. Declared after the
  # before_action it skips, or Rails has no callback to remove.
  skip_before_action :require_mcp_user, :only => [:register, :token]

  # Dynamic client registration (RFC 7591): a client introduces itself and gets
  # a client_id and a secret it must keep. The secret is returned exactly once.
  def register
    return head(:method_not_allowed, 'Allow' => 'POST') unless request.post?
    return render :json => { :error => 'invalid_request' }, :status => :bad_request unless RedmineSensei.mcp_enabled?

    payload = JSON.parse(request.raw_post) rescue {}
    client, secret = SenseiMcpClient.register!(payload['client_name'].to_s)
    render :json => { :client_id => client.client_id, :client_secret => secret,
                      :grant_types => ['client_credentials'],
                      :token_endpoint_auth_method => 'client_secret_post' },
           :status => :created
  end

  # Client-credentials grant: the same permissions as an API key, with a lifetime
  # so a leaked token stops working on its own.
  def token
    return head(:method_not_allowed, 'Allow' => 'POST') unless request.post?
    return render :json => { :error => 'invalid_request' }, :status => :bad_request unless RedmineSensei.mcp_enabled?

    grant = params[:grant_type].to_s
    unless grant.empty? || grant == 'client_credentials'
      return render :json => { :error => 'unsupported_grant_type' }, :status => :bad_request
    end

    client = SenseiMcpClient.authenticate(params[:client_id], params[:client_secret])
    return render :json => { :error => 'invalid_client' }, :status => :unauthorized if client.nil?

    raw, lifetime = client.issue_token!
    render :json => { :access_token => raw, :token_type => 'Bearer', :expires_in => lifetime }
  end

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
      capabilities = { :tools => {} }
      capabilities[:resources] = {} unless server_token_auth?
      result = { :protocolVersion => PROTOCOL_VERSION,
                 :capabilities => capabilities,
                 :serverInfo => { :name => 'redmine_sensei', :version => RedmineSensei::VERSION } }
      # Read on every call, so an administrator editing the text changes what
      # the next client is told without a restart.
      instructions = RedmineSensei.settings['mcp_instructions'].to_s
      result[:instructions] = instructions unless instructions.strip.empty?
      rpc_result(id, result)
    when 'ping'
      rpc_result(id, {})
    when 'tools/list'
      rpc_result(id, :tools => tools)
    when 'tools/call'
      call_tool(id, params['name'].to_s, params['arguments'] || {})
    when 'resources/list'
      return server_token_denied(id) if server_token_auth?

      rpc_result(id, :resources => resources)
    when 'resources/read'
      return server_token_denied(id) if server_token_auth?

      read_resource(id, params)
    else
      rpc_error(id, -32601, "Method not found: #{method}")
    end
  end

  # The generated server token is for plugins that only need a completion. It
  # must not reach the proposal workflow or the attachment resources, which are
  # for a reviewer's own API key or OAuth token.
  def server_token_denied(id)
    rpc_error(id, -32000, 'not available with the server token')
  end

  def tools
    return (RedmineSensei.mcp_chat_enabled? ? [ai_chat_tool] : []) if server_token_auth?

    list = [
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
    list << ai_chat_tool if RedmineSensei.mcp_chat_enabled?
    list
  end

  def ai_chat_tool
    { :name => 'ai_chat',
      :description => 'Ask the configured model for a plain completion. Counts against the per-user daily question limit.',
      :inputSchema => { :type => 'object',
                        :properties => { :prompt => { :type => 'string' },
                                         :system => { :type => 'string' } },
                        :required => ['prompt'] } }
  end

  def call_tool(id, name, arguments)
    return server_token_denied(id) if server_token_auth? && name != 'ai_chat'

    case name
    when 'list_proposals' then tool_content(id, list_proposals(arguments))
    when 'get_proposal' then tool_content(id, get_proposal(arguments))
    when 'approve_proposal' then tool_content(id, approve_proposal(arguments))
    when 'reject_proposal' then tool_content(id, reject_proposal(arguments))
    when 'ai_chat' then call_ai_chat(id, arguments)
    else rpc_error(id, -32602, "Unknown tool: #{name}")
    end
  rescue RedmineSensei::Applier::Error, ActiveRecord::RecordInvalid => e
    rpc_error(id, -32000, e.message)
  rescue RedmineSensei::LlmClient::Error => e
    rpc_error(id, -32000, e.message)
  end

  # A plain completion: no records are read and nothing is written. Off unless
  # mcp_chat_enabled is on, requires the chat permission, and counts against the
  # same per-user quota as the Ask panel.
  def call_ai_chat(id, arguments)
    arguments = {} unless arguments.is_a?(Hash)
    return rpc_error(id, -32000, 'ai_chat is disabled in the plugin settings') unless RedmineSensei.mcp_chat_enabled?
    unless User.current.allowed_to_globally?(:use_sensei_chat)
      return rpc_error(id, -32000, 'permission denied: use_sensei_chat')
    end

    prompt = arguments['prompt'].to_s.strip
    return rpc_error(id, -32602, 'prompt is required') if prompt.empty?
    return rpc_error(id, -32000, 'daily question limit reached') if SenseiUsage.over_quota?(User.current)

    response = RedmineSensei::LlmClient.new.chat(ai_chat_messages(prompt, arguments['system']))
    SenseiUsage.record(User.current, :prompt_tokens => response.prompt_tokens,
                                      :completion_tokens => response.completion_tokens)
    tool_content(id, { 'text' => response.content.to_s, 'model' => response.model })
  end

  def ai_chat_messages(prompt, system)
    messages = []
    system_text = system.to_s.strip
    messages << { :role => 'system', :content => system_text } unless system_text.empty?
    messages << { :role => 'user', :content => prompt }
    messages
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
  # Attachments of issues the caller may read, as metadata only. The bytes are
  # deliberately not listed: a client should ask for the one file it needs, and
  # the visibility check has already happened here, so a filename of a private
  # issue never appears.
  def resources
    rows = Attachment.where(:container_type => 'Issue')
                     .where(:container_id => Issue.visible(User.current).select(:id))
                     .order(:id => :asc)
                     .limit(MAX_RESOURCES_LISTED)

    rows.map do |attachment|
      { :uri => resource_uri(attachment),
        :name => attachment.filename.to_s,
        :description => "#{attachment.filesize.to_i} bytes",
        :mimeType => mime_type_for(attachment) }
    end
  end

  def read_resource(id, params)
    uri = params['uri'].to_s
    issue_id, attachment_id = parse_resource_uri(uri)
    return rpc_error(id, -32602, 'Invalid resource URI') if issue_id.nil?

    issue = Issue.find_by(:id => issue_id)
    attachment = issue&.attachments&.find_by(:id => attachment_id)
    return rpc_error(id, -32602, 'Attachment not found') unless issue&.visible?(User.current) && attachment
    if attachment.filesize.to_i > MAX_RESOURCE_BYTES
      return rpc_error(id, -32602, "Attachment exceeds #{MAX_RESOURCE_BYTES} byte limit")
    end

    raw = begin
      File.binread(attachment.diskfile)
    rescue SystemCallError => e
      # The row survived but the file did not: a bad parameter from the client's
      # point of view, not an internal failure.
      return rpc_error(id, -32602, "Attachment file is unavailable: #{e.class}")
    end

    rpc_result(id, :contents => [{
      :uri => uri,
      :mimeType => mime_type_for(attachment),
      :blob => Base64.strict_encode64(raw)
    }])
  end

  # sensei://issues/<issue_id>/attachments/<attachment_id>
  # Split and compared, never matched: no regular expressions.
  def parse_resource_uri(uri)
    prefix = 'sensei://issues/'
    return [nil, nil] unless uri.start_with?(prefix)

    parts = uri.delete_prefix(prefix).split('/')
    return [nil, nil] unless parts.size == 3 && parts[1] == 'attachments'
    return [nil, nil] unless integer_text?(parts[0]) && integer_text?(parts[2])

    [parts[0].to_i, parts[2].to_i]
  end

  def integer_text?(text)
    value = text.to_s
    return false if value.empty?
    return false if value.length > 9

    value.each_char.all? { |char| char >= '0' && char <= '9' }
  end

  def resource_uri(attachment)
    "sensei://issues/#{attachment.container_id}/attachments/#{attachment.id}"
  end

  def mime_type_for(attachment)
    attachment.content_type.to_s.empty? ? 'application/octet-stream' : attachment.content_type
  end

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
      :target_type => proposal.target_type, :status => proposal.status, :changes => proposal.changes, :rationale => proposal.rationale,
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
  # An OAuth access token or the generated server token is a peer of the API key:
  # both name the same administrator account, so a client that only knows the
  # token still acts as an administrator and every tool keeps checking project
  # permissions. The server token is narrower: it only reaches ai_chat.
  def require_mcp_user
    return if User.current.logged?
    return if bearer_token_user

    render :json => rpc_error(nil, -32000, 'authentication required'),
           :status => :unauthorized
  end

  def bearer_token_user
    header = request.headers['Authorization'].to_s
    prefix = 'Bearer '
    return nil unless header.start_with?(prefix)

    raw = header[prefix.length..].to_s.strip
    if RedmineSensei.mcp_server_token?(raw)
      @server_token_auth = true
    elsif SenseiMcpAccessToken.for(raw).present?
      @server_token_auth = false
    else
      return nil
    end

    user = User.active.where(:admin => true).order(:id).first
    return nil if user.nil?

    User.current = user
    user
  end

  def server_token_auth?
    @server_token_auth == true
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
