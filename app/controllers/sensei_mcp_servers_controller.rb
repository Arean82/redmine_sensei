# frozen_string_literal: true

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
