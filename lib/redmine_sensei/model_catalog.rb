# frozen_string_literal: true

require 'net/http'
require 'uri'
require 'json'
require 'digest'

module RedmineSensei
  # Asks an OpenAI-compatible provider which models it offers, so the model name
  # does not have to be maintained by hand in the settings page.
  #
  # This is a convenience, not a requirement: providers without a /models
  # endpoint simply return an error here and the operator types the name. The
  # list is cached because it changes rarely and some providers rate-limit it.
  class ModelCatalog
    class Error < StandardError; end
    class ConfigurationError < Error; end
    class ResponseError < Error; end
    class TransportError < Error; end

    CACHE_TTL = 1.hour
    MAX_MODELS = 300
    ERROR_BODY_PREVIEW = 200

    Result = Struct.new(:models, :error, keyword_init: true) do
      def ok?
        error.nil?
      end
    end

    # Same endpoint tolerance as the chat client: a base URL or the full
    # completions URL, with the query string preserved (Azure needs it).
    def self.models_url(endpoint)
      uri = URI.parse(endpoint.to_s)
      path = uri.path.to_s
      suffix = '/chat/completions'
      path = path[0, path.length - suffix.length] if path.end_with?(suffix)
      uri.path = "#{path.chomp('/')}/models"
      uri.to_s
    rescue URI::InvalidURIError
      endpoint.to_s
    end

    def self.cache_key(settings)
      digest = Digest::SHA256.hexdigest(settings['endpoint'].to_s)
      "redmine_sensei/models/#{digest[0, 16]}"
    end

    def self.cached(settings = RedmineSensei.settings)
      value = Rails.cache.read(cache_key(settings))
      value.is_a?(Array) ? value : []
    end

    def self.cached_at(settings = RedmineSensei.settings)
      Rails.cache.read("#{cache_key(settings)}/at")
    end

    # Fetches and stores the list. On failure the previously cached list is
    # left alone: a provider outage should not empty the dropdown.
    def self.refresh(settings = RedmineSensei.settings, http_factory: nil)
      result =
        begin
          Result.new(:models => new(settings, :http_factory => http_factory).fetch)
        rescue Error => e
          Result.new(:models => [], :error => e.message)
        end

      if result.ok?
        Rails.cache.write(cache_key(settings), result.models, :expires_in => CACHE_TTL)
        Rails.cache.write("#{cache_key(settings)}/at", Time.current, :expires_in => CACHE_TTL)
      end
      result
    end

    def initialize(settings, http_factory: nil)
      @settings = settings
      @http_factory = http_factory
    end

    def fetch
      raise ConfigurationError, 'Sensei has no endpoint configured' if endpoint.blank?

      uri = URI.parse(protocol.models_url(endpoint))
      unless %w[http https].include?(uri.scheme) && uri.host.present?
        raise ConfigurationError, 'Sensei endpoint must be an absolute http or https URL'
      end

      response = http_for(uri).request(build_request(uri))
      interpret(response)
    rescue URI::InvalidURIError
      raise ConfigurationError, 'Sensei endpoint is not a valid URL'
    rescue Timeout::Error, Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::EADDRNOTAVAIL,
           SocketError, OpenSSL::SSL::SSLError, EOFError, IOError => e
      raise TransportError, "#{e.class}: #{e.message}"
    end

    private

    def build_request(uri)
      request = Net::HTTP::Get.new(uri.request_uri)
      request['Accept'] = 'application/json'
      protocol.headers(api_key, endpoint).each { |key, value| request[key] = value } if api_key.present?
      request
    end

    def http_for(uri)
      return @http_factory.call(uri) if @http_factory

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = timeout
      http.read_timeout = timeout
      http
    end

    def interpret(response)
      unless response.is_a?(Net::HTTPSuccess)
        return raise ResponseError, "provider returned HTTP #{response.code}: #{preview(response.body)}"
      end

      models = normalise(protocol.parse_models(JSON.parse(response.body.to_s)))
      return raise ResponseError, 'the provider returned an empty model list' if models.empty?

      models.first(MAX_MODELS)
    rescue JSON::ParserError
      raise ResponseError, 'provider returned a response that is not JSON'
    end

    # OpenAI shape: {"data": [{"id": "..."}]}. Also tolerates a list of strings
    # and objects that use "name", which some compatible servers do.
    # Adapters return the ids they found; sorting and de-duplication stay here so
    # the settings list cannot differ by provider.
    def normalise(models)
      Array(models).map(&:to_s).map(&:strip).reject(&:empty?).uniq.sort
    end

    def extract_models(body)
      list =
        if body.is_a?(Hash) && body['data'].is_a?(Array)
          body['data']
        elsif body.is_a?(Array)
          body
        else
          []
        end

      names = list.filter_map do |entry|
        case entry
        when String then entry
        when Hash then entry['id'] || entry['name']
        end
      end

      names.map(&:to_s).map(&:strip).reject(&:empty?).uniq.sort
    end

    def preview(body)
      text = body.to_s.strip
      text.length > ERROR_BODY_PREVIEW ? "#{text[0, ERROR_BODY_PREVIEW]}…" : text
    end

    def protocol
      @protocol ||= RedmineSensei::Protocols.for(@settings)
    end

    def endpoint
      @settings['endpoint'].to_s.strip
    end

    def api_key
      from_env = ENV[RedmineSensei::API_KEY_ENV].to_s.strip
      return from_env if from_env.present?

      RedmineSensei.decrypt_api_key(@settings['api_key'].to_s.strip)
    end

    def timeout
      RedmineSensei.request_timeout(@settings)
    end
  end
end
