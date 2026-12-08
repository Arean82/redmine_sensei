# frozen_string_literal: true

require 'net/http'
require 'uri'
require 'json'

module RedmineSensei
  # Minimal OpenAI-compatible chat client. Deliberately dependency-free: the
  # plugin does not force a gem on installations that already run a provider.
  #
  # Retries once on 429/5xx. That is the whole resilience story: a timeout or a
  # bad answer fails the run and is visible in the runs list, rather than being
  # hidden behind a long retry chain that keeps a job busy.
  class LlmClient
    class Error < StandardError; end
    class ConfigurationError < Error; end
    class ResponseError < Error; end
    class TransportError < Error; end

    Response = Struct.new(:content, :model, :prompt_tokens, :completion_tokens,
                          :latency_ms, :tool_calls, keyword_init: true)

    RETRYABLE_STATUS = [429, 500, 502, 503, 504].freeze
    # Some OpenAI-compatible layers reject response_format outright (Anthropic's
    # compatibility layer returns 400 for json_object). The plugin asks for JSON
    # in the prompt anyway, so the field is a hint that can be dropped.
    JSON_MODE_REJECTED_STATUS = [400, 422].freeze
    MAX_ATTEMPTS = 2
    RETRY_DELAY = 1
    ERROR_BODY_PREVIEW = 200

    # Accepts either a base URL (…/v1) or the full completions URL, so an
    # operator can paste the value their provider documents.
    def self.completions_url(endpoint)
      uri = URI.parse(endpoint.to_s)
      path = uri.path.to_s
      path = "#{path.chomp('/')}/chat/completions" unless path.end_with?('/chat/completions')
      uri.path = path
      uri.to_s
    rescue URI::InvalidURIError
      endpoint.to_s
    end

    def initialize(settings = RedmineSensei.settings, api_key: nil, http_factory: nil, sleeper: nil)
      @settings = settings
      @api_key = api_key
      @http_factory = http_factory
      @sleeper = sleeper || ->(seconds) { Kernel.sleep(seconds) }
    end

    def configured?
      endpoint.present? && api_key.present? && model.present?
    end

    # model:          overrides the configured model for this call (routing).
    # fallback_model: tried once when the first model refuses, throttles or the
    #                 transport fails. A configuration error is never retried:
    #                 a wrong endpoint or key is not fixed by a second model.
    def chat(messages, model: nil, fallback_model: nil, schema: nil, tools: nil)
      ensure_configured!

      candidates = [model.presence || self.model]
      candidates << fallback_model.to_s.strip if fallback_model.present?

      last_error = nil
      candidates.uniq.each do |candidate|
        begin
          return perform(messages, candidate, schema, tools)
        rescue ResponseError, TransportError => e
          last_error = e
          Rails.logger.warn("redmine_sensei: model #{candidate} failed: #{e.message}")
        end
      end

      raise last_error
    end

    # Streams a chat completion, yielding each content delta. Returns the whole
    # text when the provider emits no streaming markers, so a non-streaming
    # provider still produces an answer instead of an empty one.
    def chat_stream(messages, model: nil, tools: nil, &block)
      ensure_configured!
      uri = URI.parse(endpoint)
      ensure_supported_scheme!(uri)

      request = Net::HTTP::Post.new(uri.request_uri)
      request['Content-Type'] = 'application/json'
      request['Accept'] = 'text/event-stream'
      request['Authorization'] = "Bearer #{api_key}"
      request.body = { :model => model.presence || self.model, :messages => messages,
                       :temperature => temperature, :stream => true }.to_json

      collected = +''
      http_for(uri).request(request) do |response|
        unless response.is_a?(Net::HTTPSuccess)
          raise ResponseError, "provider returned HTTP #{response.code}: #{preview(response.body)}"
        end

        response.read_body do |chunk|
          self.class.stream_deltas(chunk).each do |delta|
            collected << delta
            block.call(delta) if block
          end
        end
      end

      Response.new(:content => collected, :model => model.presence || self.model,
                   :prompt_tokens => nil, :completion_tokens => nil, :latency_ms => nil)
    end

    # Pulls the content deltas out of an SSE chunk. A class method so the parsing
    # can be tested without a socket.
    def self.stream_deltas(chunk)
      deltas = []
      chunk.to_s.split("\n").each do |line|
        text = line.strip
        next if text.empty?
        next if text.start_with?(':', 'event:')

        payload = text.start_with?('data:') ? text[5..].to_s.strip : text
        next if payload.empty? || payload == '[DONE]'

        begin
          parsed = JSON.parse(payload)
        rescue JSON::ParserError
          next
        end
        delta = parsed.dig('choices', 0, 'delta', 'content')
        deltas << delta if delta.is_a?(String) && !delta.empty?
      end
      deltas
    end

    # Embeddings endpoint. Returns an array of floats, or nil when the provider
    # does not implement it. Never raises for a missing feature: semantic context
    # is an optional enhancement, not a requirement.
    def embed(text, model:)
      return nil if text.to_s.strip.length < 3

      uri = URI.parse(embedding_url)
      ensure_supported_scheme!(uri)
      request = Net::HTTP::Post.new(uri.request_uri)
      request['Content-Type'] = 'application/json'
      request['Authorization'] = "Bearer #{api_key}"
      request.body = { :model => model, :input => text }.to_json

      response = http_for(uri).request(request)
      return nil unless response.is_a?(Net::HTTPSuccess)

      parsed = JSON.parse(response.body.to_s)
      values = parsed.dig('data', 0, 'embedding')
      values.is_a?(Array) ? values.map(&:to_f) : nil
    rescue StandardError => e
      Rails.logger.warn("redmine_sensei: embeddings unavailable: #{e.class}: #{e.message}")
      nil
    end

    def embedding_url
      self.class.embedding_url(endpoint)
    end

    def self.embedding_url(endpoint)
      uri = URI.parse(endpoint.to_s)
      path = uri.path.to_s
      path = "#{path.chomp('/')}/embeddings" unless path.end_with?('/embeddings')
      uri.path = path
      uri.to_s
    rescue URI::InvalidURIError
      endpoint.to_s
    end

    private

    def perform(messages, model_name, schema, tools = nil)
      uri = URI.parse(endpoint)
      ensure_supported_scheme!(uri)

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      response = nil
      modes(schema).each do |mode|
        response = send_with_retries(uri, messages, model_name, mode, schema, tools)
        # :none is the last resort: whatever it returns is the answer, including
        # an error, which interpret turns into the provider's message.
        break if mode == :none || !json_mode_rejected?(response)

        Rails.logger.info("redmine_sensei: provider rejected #{mode}, retrying with a looser format")
      end
      latency = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round

      interpret(response, latency, model_name)
    rescue URI::InvalidURIError
      raise ConfigurationError, 'Sensei endpoint is not a valid URL'
    rescue Timeout::Error, Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::EADDRNOTAVAIL,
           SocketError, OpenSSL::SSL::SSLError, EOFError, IOError => e
      raise TransportError, "#{e.class}: #{e.message}"
    end

    def ensure_configured!
      return if configured?

      raise ConfigurationError,
            'Sensei is not configured: set the endpoint, API key and model in the plugin settings'
    end

    def ensure_supported_scheme!(uri)
      return if %w[http https].include?(uri.scheme) && uri.host.present?

      raise ConfigurationError, 'Sensei endpoint must be an absolute http or https URL'
    end

    def modes(schema)
      schema ? [:json_schema, :json_object, :none] : [:json_object, :none]
    end

    def send_with_retries(uri, messages, model_name, mode, schema, tools = nil)
      attempts = 0
      loop do
        attempts += 1
        response = request_once(uri, messages, model_name, mode, schema, tools)
        return response unless retryable?(response) && attempts < MAX_ATTEMPTS

        @sleeper.call(RETRY_DELAY)
        Rails.logger.warn("redmine_sensei: provider returned #{response.code}, retrying")
      end
    end

    def request_once(uri, messages, model_name, mode, schema, tools = nil)
      request = Net::HTTP::Post.new(URI.parse(completions_url).request_uri)
      request['Content-Type'] = 'application/json'
      request['Authorization'] = "Bearer #{api_key}"
      request.body = body(messages, mode, model_name, schema, tools)
      http_for(uri).request(request)
    end

    def http_for(uri)
      return @http_factory.call(uri) if @http_factory

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = timeout
      http.read_timeout = timeout
      http
    end

    def body(messages, mode, model_name, schema, tools = nil)
      payload = {
        :model => model_name,
        :messages => messages,
        :temperature => temperature
      }
      response_format = format_for(mode, schema)
      payload[:response_format] = response_format if response_format
      payload[:tools] = tools if tools.present?
      payload.to_json
    end

    def format_for(mode, schema)
      case mode
      when :json_schema
        { :type => 'json_schema',
          :json_schema => { :name => 'sensei_changes', :strict => false, :schema => schema } }
      when :json_object
        { :type => 'json_object' }
      end
    end

    def interpret(response, latency, model_name)
      unless response.is_a?(Net::HTTPSuccess)
        return raise ResponseError, "provider returned HTTP #{response.code}: #{preview(response.body)}"
      end

      body = JSON.parse(response.body.to_s)
      message = body.dig('choices', 0, 'message') || {}
      content = message['content']
      tool_calls = message['tool_calls']
      # A message that asks for a tool has no content yet; that is not an error.
      if content.nil? && Array(tool_calls).empty?
        raise ResponseError, 'provider returned no message content'
      end

      usage = body['usage'] || {}
      Response.new(
        :content => content,
        :model => body['model'] || model_name,
        :prompt_tokens => usage['prompt_tokens'],
        :completion_tokens => usage['completion_tokens'],
        :latency_ms => latency,
        :tool_calls => tool_calls
      )
    rescue JSON::ParserError
      raise ResponseError, 'provider returned a response that is not JSON'
    end

    def retryable?(response)
      RETRYABLE_STATUS.include?(response.code.to_i)
    end

    def json_mode_rejected?(response)
      JSON_MODE_REJECTED_STATUS.include?(response.code.to_i)
    end

    def preview(body)
      text = body.to_s.strip
      text.length > ERROR_BODY_PREVIEW ? "#{text[0, ERROR_BODY_PREVIEW]}…" : text
    end

    def completions_url
      self.class.completions_url(endpoint)
    end

    def endpoint
      @settings['endpoint'].to_s.strip
    end

    # Environment first, then the stored setting, so a deployment can keep the
    # key out of the database without changing how the plugin is configured.
    def api_key
      return @api_key if @api_key.present?

      from_env = ENV[RedmineSensei::API_KEY_ENV].to_s.strip
      return from_env if from_env.present?

      # The stored value may be ciphertext; decrypting here is what keeps the
      # Authorization header a real key instead of an "enc:..." blob.
      RedmineSensei.decrypt_api_key(@settings['api_key'].to_s.strip)
    end

    def model
      @settings['model'].to_s.strip
    end

    def timeout
      RedmineSensei.request_timeout(@settings)
    end

    def temperature
      RedmineSensei.temperature(@settings)
    end
  end
end
