# frozen_string_literal: true

require 'uri'

# Admin surface for the MCP servers Sensei consumes. Each row carries its own
# transport and credential, and its tools are exposed to the read-only tool loop
# under that row's prefix.
class SenseiMcpServersController < ApplicationController
  accept_api_auth :index, :create, :update, :destroy

  layout 'admin'

  before_action :require_admin
  before_action :find_server, :only => [:edit, :update, :destroy, :test]

  def index
    @servers = SenseiMcpServer.ordered.to_a
    @legacy_enabled = RedmineSensei.settings['mcp_client_enabled'].to_s == '1'
    @legacy_url = RedmineSensei.settings['mcp_client_url'].to_s
    @cached = @servers.index_with { |server| cached_tools(server) }

    respond_to do |format|
      format.html
      format.json { render :json => @servers.map { |server| server_json(server) } }
    end
  end

  def new
    @server = SenseiMcpServer.new(:transport => 'http', :enabled => true, :prefix => 'mcp__',
                                  :cache_minutes => 10, :timeout => 5, :read_only => true)
  end

  def create
    @server = SenseiMcpServer.new(server_params)
    if @server.save
      RedmineSensei::McpClient.reset!(RedmineSensei::McpClient.from_row(@server))
      flash[:notice] = l(:notice_sensei_mcp_server_created)
      respond_to do |format|
        format.html { redirect_to sensei_mcp_servers_path }
        format.json { render :json => server_json(@server), :status => :created }
      end
    else
      respond_to do |format|
        format.html { render :action => 'new' }
        format.json { render :json => { :errors => @server.errors.full_messages }, :status => :unprocessable_entity }
      end
    end
  end

  def edit
  end

  def update
    @server.attributes = server_params
    if @server.save
      RedmineSensei::McpClient.reset!(RedmineSensei::McpClient.from_row(@server))
      flash[:notice] = l(:notice_sensei_mcp_server_updated)
      respond_to do |format|
        format.html { redirect_to sensei_mcp_servers_path }
        format.json { render :json => server_json(@server) }
      end
    else
      respond_to do |format|
        format.html { render :action => 'edit' }
        format.json { render :json => { :errors => @server.errors.full_messages }, :status => :unprocessable_entity }
      end
    end
  end

  def destroy
    @server.destroy
    flash[:notice] = l(:notice_sensei_mcp_server_deleted)
    respond_to do |format|
      format.html { redirect_to sensei_mcp_servers_path }
      format.json { head :no_content }
    end
  end

  # Discovery against the live server, so an administrator sees the tools it
  # really serves instead of trusting the stored configuration.
  def test
    config = RedmineSensei::McpClient.from_row(@server)
    tools = RedmineSensei::McpClient.tools(config, :refresh => true)
    @tools = tools
    @error = nil
  rescue StandardError => e
    @tools = []
    @error = "#{e.class}: #{e.message}"
  ensure
    render :action => 'test'
  end

  # Creates the dynamic rows the administrator added on the index page in one
  # request. Each row is validated on its own so a bad row cannot block the
  # valid ones; both lists are reported back.
  def bulk_create
    entries = bulk_entries
    if entries.empty?
      return render :json => { :ok => false, :errors => [l(:text_sensei_mcp_bulk_empty)] },
                    :status => :unprocessable_entity
    end

    created = []
    errors = []
    entries.each_with_index do |entry, index|
      data = bulk_data(entry)
      server = SenseiMcpServer.new(bulk_attributes(data))
      if server.save
        RedmineSensei::McpClient.reset!(RedmineSensei::McpClient.from_row(server))
        created << server
      else
        label = data['name'].to_s.strip
        label = "##{index + 1}" if label.empty?
        errors << "#{label}: #{server.errors.full_messages.join(', ')}"
      end
    end

    respond_to do |format|
      format.html do
        if errors.empty?
          flash[:notice] = l(:notice_sensei_mcp_servers_created, :count => created.size)
        else
          flash[:warning] = l(:text_sensei_mcp_bulk_partial, :created => created.size,
                             :failed => errors.size, :errors => errors.join('; '))
        end
        redirect_to sensei_mcp_servers_path
      end
      format.json do
        render :json => { :ok => errors.empty?,
                          :created => created.map { |server| server_json(server) },
                          :errors => errors }
      end
    end
  end

  # Reads an MCP settings document (the import card has the browser read the
  # selected file and post its text) and, when asked to, creates the server row
  # from it. Preview only answers what the document says, with the token masked,
  # so the administrator decides before anything is stored.
  def import
    parsed = RedmineSensei::McpImportXml.parse(params[:document])
    unless parsed[:ok]
      return render :json => { :ok => false, :errors => parsed[:errors] }, :status => :unprocessable_entity
    end

    config = parsed[:config]
    answer = { :ok => true, :warnings => parsed[:warnings], :preview => import_preview(config) }
    if params[:commit].to_s == '1'
      @server = SenseiMcpServer.new(import_attributes(config))
      unless @server.save
        return render :json => { :ok => false, :errors => @server.errors.full_messages },
                      :status => :unprocessable_entity
      end
      RedmineSensei::McpClient.reset!(RedmineSensei::McpClient.from_row(@server))
      answer[:created] = server_json(@server)
    end
    render :json => answer
  end

  private

  # The token is deliberately absent: it is a credential, not configuration a
  # client needs to read back.
  def server_json(server)
    {
      :id => server.id,
      :name => server.name,
      :url => server.url,
      :transport => server.transport,
      :command => server.command,
      :arguments => server.arguments,
      :prefix => server.prefix,
      :cache_minutes => server.cache_minutes,
      :timeout => server.timeout,
      :read_only => server.read_only,
      :enabled => server.enabled,
      :instructions => server.instructions,
      :created_at => server.created_at,
      :updated_at => server.updated_at
    }
  end

  def find_server
    @server = SenseiMcpServer.find_by(:id => params[:id])
    render_404 if @server.nil?
  end

  def cached_tools(server)
    RedmineSensei::McpClient.tools(RedmineSensei::McpClient.from_row(server))
  rescue StandardError
    nil
  end


  def import_attributes(config)
    attributes = {
      :name => unique_server_name(config[:name]),
      :transport => 'http',
      :url => config[:url],
      :prefix => unique_prefix(config[:prefix]),
      :cache_minutes => config[:cache_minutes],
      :timeout => config[:timeout],
      :read_only => true,
      :enabled => config[:enabled],
      :instructions => config[:instructions]
    }
    attributes[:token_plain] = config[:token] if config[:token].present?
    attributes
  end

  # The name is unique in the table, so a second import of the same document gets
  # a numbered name instead of being refused.
  def unique_server_name(base)
    # The parser always names a document's server (root element or host label),
    # so a blank base only reaches here from a caller that had neither.
    candidate = base.to_s.strip
    candidate = SenseiMcpServer.column_defaults['prefix'].to_s.sub(/__\z/, '') if candidate.empty?
    base = candidate
    index = 2
    while SenseiMcpServer.exists?(:name => candidate)
      candidate = "#{base}-#{index}"
      index += 1
    end
    candidate
  end

  # Two servers sharing a prefix would register the same tool names, so a second
  # import of the same document gets a numbered prefix ("agile-2__").
  def unique_prefix(base)
    candidate = base.to_s.strip
    return candidate if candidate.empty?
    return candidate unless SenseiMcpServer.exists?(:prefix => candidate)

    stem = candidate.sub(/__\z/, '')
    index = 2
    loop do
      option = "#{stem}-#{index}__"
      return option unless SenseiMcpServer.exists?(:prefix => option)

      index += 1
    end
  end

  # The token never leaves the server: only that it is there and how long it is.
  def import_preview(config)
    token = config[:token].to_s
    { :name => config[:name], :url => config[:url], :prefix => config[:prefix],
      :enabled => config[:enabled], :instructions => config[:instructions],
      :timeout => config[:timeout], :cache_minutes => config[:cache_minutes],
      :tools => config[:tools],
      :token => (token.empty? ? '' : l(:text_sensei_mcp_import_token_masked, :count => token.length)) }
  end

  # Rows posted as servers[0][url], servers[1][url]... (what the repeater sends)
  # or as an array. Fully blank rows (the template left untouched) are skipped.
  def bulk_entries
    raw = params[:servers]
    return [] if raw.nil?

    list = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw
    list = list.values if list.is_a?(Hash)
    return [] unless list.is_a?(Array)

    list.map { |entry| bulk_data(entry) }.reject { |data| data.values.all? { |value| value.to_s.strip.empty? } }
  end

  def bulk_data(entry)
    raw = entry.respond_to?(:to_unsafe_h) ? entry.to_unsafe_h : entry
    return {} unless raw.is_a?(Hash)

    raw.each_with_object({}) { |(key, value), data| data[key.to_s] = value }
  end

  def bulk_attributes(data)
    transport = data['transport'].to_s.strip
    transport = 'http' if transport.empty?
    name = data['name'].to_s.strip
    name = derived_bulk_name(data) if name.empty?
    prefix = data['prefix'].to_s.strip
    prefix = "#{slug(name)}__" if prefix.empty?

    attributes = {
      :name => name,
      :transport => transport,
      :url => data['url'].to_s.strip,
      :command => data['command'].to_s.strip.presence,
      :prefix => prefix,
      :cache_minutes => value_or_default(data['cache_minutes'],
                                         SenseiMcpServer.column_defaults['cache_minutes'].to_i),
      :timeout => value_or_default(data['timeout'], SenseiMcpServer.column_defaults['timeout'].to_i),
      :read_only => true,
      :enabled => !%w[0 false no off].include?(data['enabled'].to_s.strip.downcase),
      :instructions => data['instructions'].to_s.strip.presence
    }
    attributes[:token_plain] = data['token'].to_s.strip if data['token'].to_s.strip.present?
    attributes
  end

  def derived_bulk_name(data)
    slug(data['url'].to_s)
  end

  # A URL host or a name reduced to the characters a server name may contain:
  # "https://mcp.example.com/x" on its own labels the row "mcp".
  def slug(value)
    text = value.to_s.strip
    if text.include?('://')
      host = begin
        URI.parse(text).host.to_s
      rescue URI::InvalidURIError
        ''
      end
      text = host.split('.').first.to_s
    end
    cleaned = text.tr('^a-zA-Z0-9_', '')
    cleaned.empty? ? SenseiMcpServer.column_defaults['prefix'].to_s.sub(/__\z/, '') : cleaned
  end

  def value_or_default(raw, default)
    text = raw.to_s.strip
    text.empty? ? default : text
  end

  def server_params
    permitted = params[:sensei_mcp_server] || {}
    values = {
      :name => permitted[:name],
      :transport => permitted[:transport],
      :url => permitted[:url],
      :command => permitted[:command],
      :prefix => permitted[:prefix],
      :cache_minutes => permitted[:cache_minutes],
      :timeout => permitted[:timeout],
      :read_only => permitted[:read_only].to_s == '1',
      :enabled => permitted[:enabled].to_s == '1',
      :instructions => permitted[:instructions]
    }
    values[:arguments] = permitted[:arguments].to_s.split("\n") if permitted.key?(:arguments)
    values[:token_plain] = permitted[:token].to_s if permitted.key?(:token)
    values
  end
end
