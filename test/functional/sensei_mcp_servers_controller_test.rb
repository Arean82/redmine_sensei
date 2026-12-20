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
    assert_select 'div.contextual a[href=?]', '/sensei_mcp_servers/new', 1
    assert_select 'input#sensei-mcp-import-file[type=file]', 1
    assert_select 'textarea#sensei-mcp-import-document', 0
    assert_select 'fieldset#sensei-mcp-bulk', 1
    assert_select 'button#sensei-mcp-bulk-add', 1
    assert_select 'button#sensei-mcp-bulk-save[disabled]', 1
    assert_select 'tr#sensei-mcp-bulk-empty', 1
    assert_select 'template#sensei-mcp-bulk-template', 1
    assert_select 'button#sensei-mcp-bulk-add.sensei-action--primary', 1
    assert_select 'button#sensei-mcp-bulk-save.sensei-action', 1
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

  DOCUMENT = <<~XML.freeze
    <?xml version="1.0" encoding="UTF-8"?>
    <agile-mcp version="1">
      <server>
        <enabled>1</enabled>
        <endpoint>https://redmine.example/agile_mcp</endpoint>
        <tools>agile_sprint_velocity</tools>
      </server>
      <auth><token>a1b2c3d4</token></auth>
    </agile-mcp>
  XML

  def test_import_preview_masks_the_token_and_stores_nothing
    post :import, :params => { :document => DOCUMENT, :commit => '0' }

    assert_response :success
    data = JSON.parse(response.body)
    assert data['ok']
    assert_equal 'agile-mcp', data['preview']['name']
    assert_equal 'agile__', data['preview']['prefix']
    assert_equal 'https://redmine.example/agile_mcp', data['preview']['url']
    refute_includes data['preview']['token'].to_s, 'a1b2c3d4'
    assert_match(/8 characters/, data['preview']['token'].to_s)
    assert_equal 0, SenseiMcpServer.count
  end

  def test_import_creates_the_server_row
    assert_difference 'SenseiMcpServer.count', 1 do
      post :import, :params => { :document => DOCUMENT, :commit => '1' }
    end

    assert_response :success
    row = SenseiMcpServer.order(:id).last
    assert_equal 'agile-mcp', row.name
    assert_equal 'agile__', row.prefix
    assert_equal 'https://redmine.example/agile_mcp', row.url
    assert_equal 'a1b2c3d4', row.token_plain
    refute_includes row[:token].to_s, 'a1b2c3d4'
  end

  def test_a_second_import_gets_a_numbered_name
    post :import, :params => { :document => DOCUMENT, :commit => '1' }
    post :import, :params => { :document => DOCUMENT, :commit => '1' }

    assert_equal %w[agile-mcp agile-mcp-2], SenseiMcpServer.order(:id).pluck(:name)
  end

  def test_import_refuses_a_document_that_is_not_xml
    post :import, :params => { :document => '<agile-mcp version="1"><server>', :commit => '1' }

    assert_response :unprocessable_entity
    data = JSON.parse(response.body)
    refute data['ok']
    assert_equal 0, SenseiMcpServer.count
  end

  def test_a_non_admin_cannot_import
    @request.session[:user_id] = 2

    post :import, :params => { :document => DOCUMENT, :commit => '1' }

    assert_response 403
    assert_equal 0, SenseiMcpServer.count
  end

  def bulk_row(name, url, prefix, token = '')
    { :name => name, :url => url, :prefix => prefix, :token => token }
  end

  # :format cannot be passed to `post` in a controller test without losing the
  # session, so the JSON format comes from the Accept header instead.
  def post_bulk(servers)
    @request.env['HTTP_ACCEPT'] = 'application/json'
    post :bulk_create, :params => { :servers => servers }
  end

  def test_bulk_create_saves_every_row_in_one_request
    assert_difference 'SenseiMcpServer.count', 2 do
      post_bulk({ '0' => bulk_row('agile', 'https://redmine.example/agile_mcp', 'agile__', 'tok-a'),
                  '1' => bulk_row('erpmine', 'https://redmine.example/wk_mcp', 'wk__', 'tok-b') })
    end

    assert_response :success
    data = JSON.parse(response.body)
    assert data['ok']
    assert_equal 2, data['created'].size
    rows = SenseiMcpServer.order(:id).to_a
    assert_equal %w[agile erpmine], rows.map(&:name)
    assert_equal 'tok-a', rows.first.token_plain
    assert_equal 'tok-b', rows.last.token_plain
    assert_equal [true, true], rows.map(&:enabled)
  end

  def test_bulk_create_derives_name_and_prefix_from_the_url
    post_bulk({ '0' => { :url => 'https://mcp.example.com/mcp', :prefix => '' } })

    assert_response :success
    row = SenseiMcpServer.order(:id).last
    assert_equal 'mcp', row.name
    assert_equal 'mcp__', row.prefix
  end

  def test_bulk_create_reports_a_bad_row_and_keeps_the_valid_ones
    post_bulk({ '0' => bulk_row('agile', 'https://redmine.example/agile_mcp', 'agile__'),
                '1' => bulk_row('broken', '', 'broken__') })

    assert_response :success
    data = JSON.parse(response.body)
    refute data['ok']
    assert_equal 1, data['created'].size
    assert_equal 1, data['errors'].size
    assert_includes data['errors'].first, 'broken'
    assert_equal %w[agile], SenseiMcpServer.pluck(:name)
  end

  def test_bulk_create_refuses_duplicate_prefixes
    post_bulk({ '0' => bulk_row('one', 'https://one.example/mcp', 'same__'),
                '1' => bulk_row('two', 'https://two.example/mcp', 'same__') })

    data = JSON.parse(response.body)
    refute data['ok']
    assert_equal 1, data['created'].size
    assert_includes data['errors'].first, 'Prefix'
  end

  def test_bulk_create_skips_blank_template_rows
    post_bulk({ '0' => bulk_row('', '', ''),
                '1' => bulk_row('agile', 'https://redmine.example/agile_mcp', 'agile__') })

    assert_response :success
    assert_equal %w[agile], SenseiMcpServer.pluck(:name)
  end

  def test_bulk_create_with_no_rows_is_refused
    post_bulk({})

    assert_response :unprocessable_entity
    refute JSON.parse(response.body)['ok']
  end

  def test_a_non_admin_cannot_bulk_create
    @request.session[:user_id] = 2

    post_bulk({ '0' => bulk_row('x', 'https://x/mcp', 'x__') })

    assert_response 403
    assert_equal 0, SenseiMcpServer.count
  end
end
