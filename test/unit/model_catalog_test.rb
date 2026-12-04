# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiModelCatalogTest < ActiveSupport::TestCase
  class FakeHttp
    attr_reader :requests

    def initialize(response)
      @response = response
      @requests = []
    end

    def request(request)
      @requests << request
      @response
    end
  end

  def setup
    @previous_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
  end

  def teardown
    Rails.cache = @previous_cache
  end

  def response(klass, code, body)
    result = klass.new('1.1', code.to_s, '')
    result.instance_variable_set(:@body, body)
    result.instance_variable_set(:@read, true)
    result
  end

  def catalog(response_body_or_response, settings: {})
    @http = FakeHttp.new(response_body_or_response.is_a?(String) ? response(Net::HTTPOK, 200, response_body_or_response) : response_body_or_response)
    RedmineSensei::ModelCatalog.new(
      { 'endpoint' => 'https://api.example.com/v1', 'api_key' => 'secret' }.merge(settings),
      :http_factory => ->(_uri) { @http }
    )
  end

  def test_models_url_appends_models_to_a_base_url
    assert_equal 'https://api.example.com/v1/models',
                 RedmineSensei::ModelCatalog.models_url('https://api.example.com/v1')
  end

  def test_models_url_replaces_a_completions_path
    assert_equal 'https://api.example.com/v1/models',
                 RedmineSensei::ModelCatalog.models_url('https://api.example.com/v1/chat/completions')
  end

  def test_models_url_keeps_the_query_string
    assert_equal 'https://api.example.com/v1/models?api-version=1',
                 RedmineSensei::ModelCatalog.models_url('https://api.example.com/v1?api-version=1')
  end

  def test_lists_sorted_unique_model_ids
    body = { 'data' => [{ 'id' => 'b-model' }, { 'id' => 'a-model' }, { 'id' => 'b-model' },
                        { 'name' => 'c-model' }, 'd-model'] }.to_json

    assert_equal %w[a-model b-model c-model d-model], catalog(body).fetch
  end

  def test_sends_the_bearer_token
    catalog({ 'data' => [{ 'id' => 'a' }] }.to_json).fetch

    assert_equal 'Bearer secret', @http.requests.first['Authorization']
    assert_equal '/v1/models', @http.requests.first.path
  end

  def test_reports_an_http_error_with_the_provider_message
    error = assert_raises(RedmineSensei::ModelCatalog::ResponseError) do
      catalog(response(Net::HTTPUnauthorized, 401, 'invalid api key')).fetch
    end
    assert_includes error.message, '401'
    assert_includes error.message, 'invalid api key'
  end

  def test_reports_a_non_json_answer
    error = assert_raises(RedmineSensei::ModelCatalog::ResponseError) do
      catalog('<html>proxy</html>').fetch
    end
    assert_includes error.message, 'not JSON'
  end

  def test_reports_an_empty_list
    error = assert_raises(RedmineSensei::ModelCatalog::ResponseError) do
      catalog({ 'data' => [] }.to_json).fetch
    end
    assert_includes error.message, 'empty model list'
  end

  def test_requires_an_endpoint
    instance = RedmineSensei::ModelCatalog.new({ 'endpoint' => '' })
    assert_raises(RedmineSensei::ModelCatalog::ConfigurationError) { instance.fetch }
  end

  def test_refresh_caches_the_list
    body = { 'data' => [{ 'id' => 'a-model' }] }.to_json
    settings = { 'endpoint' => 'https://api.example.com/v1', 'api_key' => 'secret' }
    http = FakeHttp.new(response(Net::HTTPOK, 200, body))

    result = RedmineSensei::ModelCatalog.refresh(
      settings, :http_factory => ->(_uri) { http }
    )

    assert result.ok?
    assert_equal %w[a-model], RedmineSensei::ModelCatalog.cached(settings)
    assert_not_nil RedmineSensei::ModelCatalog.cached_at(settings)
  end

  def test_a_failed_refresh_keeps_the_previous_list
    settings = { 'endpoint' => 'https://api.example.com/v1', 'api_key' => 'secret' }
    Rails.cache.write(RedmineSensei::ModelCatalog.cache_key(settings), %w[previous])
    http = FakeHttp.new(response(Net::HTTPServiceUnavailable, 503, 'down'))

    result = RedmineSensei::ModelCatalog.refresh(settings, :http_factory => ->(_uri) { http })

    assert_not result.ok?
    assert_equal %w[previous], RedmineSensei::ModelCatalog.cached(settings)
  end
end
