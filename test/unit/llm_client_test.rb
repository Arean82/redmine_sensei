# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiLlmClientTest < ActiveSupport::TestCase
  class FakeHttp
    attr_reader :requests

    def initialize(responses)
      @responses = responses
      @requests = []
    end

    def request(request)
      @requests << request
      @responses.shift
    end
  end

  def response(klass, code, body)
    result = klass.new('1.1', code.to_s, '')
    result.instance_variable_set(:@body, body)
    result.instance_variable_set(:@read, true)
    result
  end

  def client(responses, settings: {})
    @http = FakeHttp.new(responses)
    RedmineSensei::LlmClient.new(
      { 'endpoint' => 'https://api.example.com/v1', 'model' => 'test-model' }.merge(settings),
      :api_key => 'secret',
      :http_factory => ->(_uri) { @http },
      :sleeper => ->(_seconds) {}
    )
  end

  def test_completions_url_appends_the_path_to_a_base_url
    assert_equal 'https://api.example.com/v1/chat/completions',
                 RedmineSensei::LlmClient.completions_url('https://api.example.com/v1')
  end

  def test_completions_url_keeps_an_explicit_path
    assert_equal 'https://api.example.com/v1/chat/completions',
                 RedmineSensei::LlmClient.completions_url('https://api.example.com/v1/chat/completions')
  end

  def test_completions_url_keeps_a_trailing_slash_and_query
    assert_equal 'https://api.example.com/v1/chat/completions?api-version=1',
                 RedmineSensei::LlmClient.completions_url('https://api.example.com/v1/?api-version=1')
  end

  def test_returns_the_parsed_response
    body = { 'model' => 'served-model',
             'choices' => [{ 'message' => { 'content' => 'hello' } }],
             'usage' => { 'prompt_tokens' => 3, 'completion_tokens' => 4 } }.to_json
    result = client([response(Net::HTTPOK, 200, body)]).chat([{ :role => 'user', :content => 'hi' }])

    assert_equal 'hello', result.content
    assert_equal 'served-model', result.model
    assert_equal 3, result.prompt_tokens
    assert_equal 4, result.completion_tokens
  end

  def test_sends_the_model_and_the_key
    body = { 'choices' => [{ 'message' => { 'content' => 'ok' } }] }.to_json
    client([response(Net::HTTPOK, 200, body)]).chat([{ :role => 'user', :content => 'hi' }])

    request = @http.requests.first
    assert_equal 'Bearer secret', request['Authorization']
    assert_equal 'test-model', JSON.parse(request.body)['model']
  end

  def test_sends_the_configured_temperature
    body = { 'choices' => [{ 'message' => { 'content' => 'ok' } }] }.to_json
    client([response(Net::HTTPOK, 200, body)], :settings => { 'temperature' => '0.9' })
      .chat([{ :role => 'user', :content => 'hi' }])

    assert_equal 0.9, JSON.parse(@http.requests.first.body)['temperature']
  end

  def test_retries_once_on_a_server_error
    body = { 'choices' => [{ 'message' => { 'content' => 'after retry' } }] }.to_json
    result = client([response(Net::HTTPServiceUnavailable, 503, 'busy'),
                     response(Net::HTTPOK, 200, body)]).chat([{ :role => 'user', :content => 'hi' }])

    assert_equal 'after retry', result.content
    assert_equal 2, @http.requests.size
  end

  def test_sends_response_format_by_default
    body = { 'choices' => [{ 'message' => { 'content' => 'ok' } }] }.to_json
    client([response(Net::HTTPOK, 200, body)]).chat([{ :role => 'user', :content => 'hi' }])

    assert_equal 'json_object', JSON.parse(@http.requests.first.body).dig('response_format', 'type')
  end

  def test_retries_without_response_format_when_the_provider_rejects_it
    body = { 'choices' => [{ 'message' => { 'content' => 'after fallback' } }] }.to_json
    result = client([response(Net::HTTPBadRequest, 400, 'response_format not supported'),
                     response(Net::HTTPOK, 200, body)]).chat([{ :role => 'user', :content => 'hi' }])

    assert_equal 'after fallback', result.content
    assert_equal 2, @http.requests.size
    assert JSON.parse(@http.requests.first.body).key?('response_format')
    assert_not JSON.parse(@http.requests.last.body).key?('response_format')
  end

  def test_a_client_error_that_is_not_about_json_mode_still_raises
    assert_raises(RedmineSensei::LlmClient::ResponseError) do
      client([response(Net::HTTPBadRequest, 400, 'model not found'),
              response(Net::HTTPBadRequest, 400, 'model not found')])
        .chat([{ :role => 'user', :content => 'hi' }])
    end
    assert_equal 2, @http.requests.size
  end

  def test_reports_the_provider_error_body
    error = assert_raises(RedmineSensei::LlmClient::ResponseError) do
      client([response(Net::HTTPBadRequest, 400, 'model not found'),
              response(Net::HTTPBadRequest, 400, 'model not found')])
        .chat([{ :role => 'user', :content => 'hi' }])
    end
    assert_includes error.message, '400'
    assert_includes error.message, 'model not found'
  end

  def test_raises_when_the_body_is_not_json
    assert_raises(RedmineSensei::LlmClient::ResponseError) do
      client([response(Net::HTTPOK, 200, '<html>proxy error</html>')])
        .chat([{ :role => 'user', :content => 'hi' }])
    end
  end

  def test_raises_when_there_is_no_content
    body = { 'choices' => [{ 'message' => {} }] }.to_json
    assert_raises(RedmineSensei::LlmClient::ResponseError) do
      client([response(Net::HTTPOK, 200, body)]).chat([{ :role => 'user', :content => 'hi' }])
    end
  end

  def test_is_not_configured_without_a_key
    not_configured = RedmineSensei::LlmClient.new(
      { 'endpoint' => 'https://api.example.com', 'model' => 'm' }, :api_key => ''
    )
    assert_not not_configured.configured?
    assert_raises(RedmineSensei::LlmClient::ConfigurationError) do
      not_configured.chat([{ :role => 'user', :content => 'hi' }])
    end
  end

  def test_rejects_a_non_http_endpoint
    bad = RedmineSensei::LlmClient.new(
      { 'endpoint' => 'ftp://example.com', 'model' => 'm' }, :api_key => 'k'
    )
    assert_raises(RedmineSensei::LlmClient::ConfigurationError) do
      bad.chat([{ :role => 'user', :content => 'hi' }])
    end
  end
end
