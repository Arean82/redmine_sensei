# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# Admin CRUD for the MCP servers Sensei consumes, plus the discovery action that
# shows what a live server really serves.
class SenseiMcpServersControllerTest < ActionController::TestCase
  def setup
    @request.session[:user_id] = 1
    @previous_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    SenseiMcpServer.delete_all
  end

  def teardown
    SenseiMcpServer.delete_all
    Rails.cache = @previous_cache
  end

  def test_index_renders_with_a_server
    SenseiMcpServer.create!(:name => 'remote', :transport => 'http', :url => 'https://mcp.example.com/mcp',
                            :prefix => 'remote_', :cache_minutes => 10, :timeout => 5,
                            :read_only => true, :enabled => true)
    RedmineSensei::McpClient.stubs(:fetch_tools).returns([{ 'name' => 'ping', 'description' => 'Ping' }])

    get :index

    assert_response :success
    assert_select 'td', :text => 'remote'
    assert_select 'a[href=?]', '/sensei_mcp_servers/new'
  end

  def test_create_stores_the_server_and_encrypts_the_token
    assert_difference 'SenseiMcpServer.count', 1 do
      post :create, :params => {
        :sensei_mcp_server => { :name => 'fresh', :transport => 'http',
                                :url => 'https://mcp.example.com/mcp', :token => 'shh',
                                :prefix => 'f_', :cache_minutes => '10', :timeout => '5',
                                :read_only => '1', :enabled => '1' }
      }
    end

    row = SenseiMcpServer.order(:id).last
    assert_equal 'shh', row.token_plain
    refute_includes row[:token].to_s, 'shh'
    assert_redirected_to sensei_mcp_servers_path
  end

  def test_an_invalid_server_reports_the_error
    post :create, :params => { :sensei_mcp_server => { :name => 'bad', :transport => 'http',
                                                       :url => '', :prefix => 'b_' } }

    assert_response :success
    assert_select '.errorExplanation, .flash.error', 0..1
    assert_equal 0, SenseiMcpServer.count
  end

  def test_update_changes_the_url
    row = SenseiMcpServer.create!(:name => 'remote', :transport => 'http', :url => 'https://old.example.com/mcp',
                                  :prefix => 'r_', :cache_minutes => 10, :timeout => 5,
                                  :read_only => true, :enabled => true)

    patch :update, :params => { :id => row.id,
                                :sensei_mcp_server => { :name => 'remote', :transport => 'http',
                                                        :url => 'https://new.example.com/mcp',
                                                        :prefix => 'r_', :cache_minutes => '10',
                                                        :timeout => '5', :read_only => '1', :enabled => '1' } }

    assert_equal 'https://new.example.com/mcp', row.reload.url
  end

  def test_destroy_removes_the_server
    row = SenseiMcpServer.create!(:name => 'gone', :transport => 'http', :url => 'https://e/mcp',
                                  :prefix => 'g_', :cache_minutes => 10, :timeout => 5,
                                  :read_only => true, :enabled => true)

    assert_difference 'SenseiMcpServer.count', -1 do
      delete :destroy, :params => { :id => row.id }
    end
  end

  def test_test_action_lists_discovered_tools
    row = SenseiMcpServer.create!(:name => 'probe', :transport => 'http', :url => 'https://e/mcp',
                                  :prefix => 'p_', :cache_minutes => 10, :timeout => 5,
                                  :read_only => true, :enabled => true)
    RedmineSensei::McpClient.stubs(:fetch_tools).returns([{ 'name' => 'ping', 'description' => 'Ping' }])

    get :test, :params => { :id => row.id }

    assert_response :success
    assert_select 'code', :text => 'p_ping'
  end

  def test_test_action_reports_a_failure_without_raising
    row = SenseiMcpServer.create!(:name => 'probe', :transport => 'http', :url => 'https://e/mcp',
                                  :prefix => 'p_', :cache_minutes => 10, :timeout => 5,
                                  :read_only => true, :enabled => true)
    RedmineSensei::McpClient.stubs(:fetch_tools).raises(RedmineSensei::McpClient::Error, 'down')

    get :test, :params => { :id => row.id }

    assert_response :success
    assert_select '.flash.error'
  end

  def test_a_non_admin_cannot_open_the_page
    @request.session[:user_id] = 2

    get :index

    assert_response 403
  end
end
