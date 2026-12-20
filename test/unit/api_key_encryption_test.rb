# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# The stored key is the one value in this plugin that must never sit in the
# settings table in clear text, because that table is what a database dump
# carries. These tests cover the three places that can get it wrong: the save
# path, and each reader that builds an Authorization header.
class SenseiApiKeyEncryptionTest < ActionController::TestCase
  tests SettingsController

  def setup
    @request.session[:user_id] = 1
    @previous = Setting['plugin_redmine_sensei']
    Setting['plugin_redmine_sensei'] = { 'enabled' => '1' }
    Setting.clear_cache
    @previous_env = ENV[RedmineSensei::API_KEY_ENV]
    ENV.delete(RedmineSensei::API_KEY_ENV)
  end

  def teardown
    Setting['plugin_redmine_sensei'] = @previous || {}
    Setting.clear_cache
    if @previous_env.nil?
      ENV.delete(RedmineSensei::API_KEY_ENV)
    else
      ENV[RedmineSensei::API_KEY_ENV] = @previous_env
    end
  end

  def stored_key
    RedmineSensei.stored_settings['api_key'].to_s
  end

  def save_key(value)
    post :plugin, :params => { :id => 'redmine_sensei',
                               :settings => { :endpoint => 'https://api.example.com/v1',
                                              :api_key => value } }
  end

  # The form posts clear text; what lands in the row must be ciphertext.
  def test_saving_the_page_encrypts_the_stored_key
    save_key('sk-plain-123')

    assert_response :redirect
    assert RedmineSensei.encrypted_api_key?(stored_key),
           "expected ciphertext, stored #{stored_key.inspect}"
    refute_includes stored_key, 'sk-plain-123'
  end

  def test_saving_the_page_encrypts_the_mcp_server_token
    post :plugin, :params => { :id => 'redmine_sensei',
                               :settings => { :mcp_server_token => 'tok-plain-123' } }

    assert_response :redirect
    stored = RedmineSensei.stored_settings['mcp_server_token'].to_s
    assert RedmineSensei.encrypted_api_key?(stored)
    refute_includes stored, 'tok-plain-123'
    assert_equal 'tok-plain-123', RedmineSensei.mcp_server_token
    assert RedmineSensei.mcp_server_token?('tok-plain-123')
    refute RedmineSensei.mcp_server_token?('another-token')
  end

  def test_every_reader_gets_the_plain_key_back
    save_key('sk-plain-123')

    assert_equal 'sk-plain-123', RedmineSensei.api_key
    assert_equal 'sk-plain-123', RedmineSensei::LlmClient.new.send(:api_key)
    assert_equal 'sk-plain-123', RedmineSensei::ModelCatalog.new(RedmineSensei.settings).send(:api_key)
  end

  # An Authorization header built from ciphertext is a 401 on every call, so the
  # client must never see the enc: form.
  def test_the_http_client_never_sends_the_ciphertext
    save_key('sk-plain-123')
    client = RedmineSensei::LlmClient.new

    refute RedmineSensei.encrypted_api_key?(client.send(:api_key)),
           'the client must send a real key, not the stored blob'
  end

  def test_saving_twice_does_not_double_encrypt
    save_key('sk-plain-123')
    first = stored_key
    save_key('sk-plain-123')

    assert RedmineSensei.encrypted_api_key?(stored_key)
    refute stored_key.start_with?(RedmineSensei::ENCRYPTED_PREFIX * 2),
           'a prefixed value must not be encrypted again'
    assert_equal 'sk-plain-123', RedmineSensei.api_key
    refute_equal first, stored_key, 'each save re-encrypts with a fresh IV'
  end

  def test_an_empty_key_stores_nothing_and_encrypts_nothing
    save_key('')

    assert_equal '', stored_key
  end

  def test_the_environment_still_wins_over_the_stored_key
    save_key('sk-stored')
    ENV[RedmineSensei::API_KEY_ENV] = 'sk-from-env'

    assert_equal 'sk-from-env', RedmineSensei.api_key
    assert_equal 'sk-from-env', RedmineSensei::LlmClient.new.send(:api_key)
  end

  def test_the_settings_page_shows_the_plain_key_not_the_ciphertext
    save_key('sk-plain-123')

    get :plugin, :params => { :id => 'redmine_sensei' }

    assert_response :success
    assert_includes @response.body, 'sk-plain-123'
    refute_includes @response.body, RedmineSensei::ENCRYPTED_PREFIX
  end

  # Round trip in isolation, so a failure points at the codec rather than a form.
  def test_the_codec_round_trips_and_is_idempotent
    encrypted = RedmineSensei.encrypt_api_key('sk-round')

    assert RedmineSensei.encrypted_api_key?(encrypted)
    assert_equal 'sk-round', RedmineSensei.decrypt_api_key(encrypted)
    assert_equal encrypted, RedmineSensei.encrypt_api_key(encrypted)
    assert_equal 'sk-plain', RedmineSensei.decrypt_api_key('sk-plain')
  end

  # The extra-server list is JSON with a token per entry, so one field can hold
  # several secrets. They are encrypted individually on save.
  def test_tokens_inside_the_additional_server_list_are_encrypted
    post :plugin, :params => {
      :id => 'redmine_sensei',
      :settings => {
        :endpoint => 'https://api.example.com/v1',
        :mcp_client_enabled => '1',
        :mcp_client_servers => '[{"url":"https://mcp.example.com/mcp","token":"sekrit-one"},' \
                               '{"url":"https://two.example.com/mcp","token":"sekrit-two"}]'
      }
    }

    raw = RedmineSensei.stored_settings['mcp_client_servers'].to_s
    refute_includes raw, 'sekrit-one'
    refute_includes raw, 'sekrit-two'

    entries = JSON.parse(raw)
    assert_equal 2, entries.size
    entries.each do |entry|
      assert RedmineSensei.encrypted_api_key?(entry['token'])
    end
    assert_equal %w[sekrit-one sekrit-two], entries.map { |e| RedmineSensei.decrypt_api_key(e['token']) }
  end

  def test_an_unparsable_server_list_is_stored_as_typed
    post :plugin, :params => {
      :id => 'redmine_sensei',
      :settings => { :endpoint => 'https://api.example.com/v1', :mcp_client_servers => 'not json {{{' }
    }

    assert_equal 'not json {{{', RedmineSensei.stored_settings['mcp_client_servers'].to_s
  end

  def test_an_already_encrypted_server_token_is_not_encrypted_twice
    encrypted = RedmineSensei.encrypt_api_key('sekrit-three')
    post :plugin, :params => {
      :id => 'redmine_sensei',
      :settings => { :endpoint => 'https://api.example.com/v1',
                     :mcp_client_servers => JSON.generate([{ 'url' => 'https://mcp.example.com/mcp',
                                                             'token' => encrypted }]) }
    }

    stored = JSON.parse(RedmineSensei.stored_settings['mcp_client_servers'].to_s).first['token']
    assert_equal encrypted, stored
    assert_equal 'sekrit-three', RedmineSensei.decrypt_api_key(stored)
  end

  # A rotated secret cannot decrypt old rows; the readers must degrade to "no
  # key" rather than raise or send garbage.
  def test_a_value_that_cannot_be_decrypted_reads_as_empty
    assert_equal '', RedmineSensei.decrypt_api_key("#{RedmineSensei::ENCRYPTED_PREFIX}not-real")
  end
end
