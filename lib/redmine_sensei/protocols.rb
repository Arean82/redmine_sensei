# frozen_string_literal: true

module RedmineSensei
  # Wire formats. Sensei originally spoke only the OpenAI chat-completions shape,
  # which meant "any provider" in practice meant "any provider with an
  # OpenAI-compatible endpoint". A requirement of "the user will use any, be it
  # DeepSeek, local, whatever" includes native Claude and native Gemini, whose
  # paths, auth headers, bodies and response shapes all differ, so each protocol
  # gets an adapter here.
  #
  # An adapter owns exactly four things: how to build the URL, what headers to
  # send, how to shape a request, and how to read a response. Everything else —
  # retries, timeouts, error mapping, the run table — stays in LlmClient, so a new
  # protocol cannot accidentally get a different resilience story.
  module Protocols
    NAMES = %w[openai anthropic gemini cohere vertex bedrock].freeze
    AUTO = 'auto'.freeze
    DEFAULT_PROTOCOL = AUTO

    # A protocol adapter must provide these; anything it cannot do it says so
    # through the supports_* predicates rather than failing at request time.
    REQUIRED_METHODS = %i[url headers body parse no_content? deltas models_url
                          parse_models supports_tools? supports_embeddings?].freeze

    class InvalidProtocol < StandardError; end

    @custom = {}
    @hosts = {}

    module_function

    # Another plugin can contribute a wire format without editing this one, which
    # is what "any provider" has to mean: a provider added next year is a
    # registration, not a core change.
    def register(name, adapter)
      key = name.to_s.strip
      raise InvalidProtocol, 'a protocol needs a name' if key.empty?
      raise InvalidProtocol, "#{key} is built in" if NAMES.include?(key) || key == AUTO

      missing = REQUIRED_METHODS.reject { |method_name| adapter.respond_to?(method_name) }
      unless missing.empty?
        raise InvalidProtocol, "#{key} is missing #{missing.join(', ')}"
      end

      custom[key] = adapter
    end

    def custom
      @custom ||= {}
    end

    # Hosts are how auto-detection stays useful for a contributed protocol: the
    # adapter cannot be found by guessing from its URL.
    def register_host(host, name)
      key = host.to_s.strip.downcase
      raise InvalidProtocol, 'a host needs a value' if key.empty?

      hosts[key] = name.to_s
    end

    def hosts
      @hosts ||= {}
    end

    # Built in first, then contributed, so the settings select is stable.
    def names
      NAMES + custom.keys.sort
    end

    # Same lifecycle as the skill registry: Redmine re-runs plugin initializers on
    # every reload, so the registries must be able to start again from empty.
    def reset_custom!
      @custom = {}
      @hosts = {}
    end

    def known?(name)
      names.include?(name.to_s)
    end

    # Explicit setting wins; auto asks the endpoint host, because an operator
    # pasting api.anthropic.com clearly means Anthropic.
    def for(settings)
      name = settings['protocol'].to_s.strip
      name = AUTO if name.empty?
      name = detect(settings['endpoint'].to_s) if name == AUTO
      adapter(name)
    end

    def adapter(name)
      key = name.to_s
      return custom[key] if custom.key?(key)

      case key
      when 'anthropic' then Anthropic
      when 'gemini' then Gemini
      else OpenAI
      end
    end

    # Contributed hosts win, longest match first, so a specific host beats a
    # broader one another plugin registered. Then the built-in hosts.
    def detect(endpoint)
      url = endpoint.to_s.downcase

      matched = hosts.keys.select { |host| url.include?(host) }.max_by(&:length)
      return hosts[matched] if matched

      return 'anthropic' if url.include?('anthropic.com')
      return 'gemini' if url.include?('generativelanguage.googleapis.com')
      return 'vertex' if url.include?('aiplatform.googleapis.com')
      return 'cohere' if url.include?('cohere.ai') || url.include?('cohere.com')
      return 'bedrock' if url.include?('bedrock-runtime.')

      'openai'
    end

    # Shared helpers. Kept as plain string work: no regular expressions anywhere
    # in this plugin.
    def append_path(endpoint, suffix)
      uri = URI.parse(endpoint.to_s)
      path = uri.path.to_s
      path = "#{path.chomp('/')}/#{suffix}" unless path.end_with?("/#{suffix}")
      uri.path = path
      uri.to_s
    rescue URI::InvalidURIError
      endpoint.to_s
    end

    def text_of(message)
      content = message[:content] || message['content']
      return content if content.is_a?(String)

      ''
    end

    def role_of(message)
      (message[:role] || message['role']).to_s
    end

    # AWS Bedrock streams as a binary event stream, not SSE: each frame is
    # [4-byte total length][4-byte headers length][4-byte prelude CRC]
    # [headers][payload][4-byte message CRC]. The payload of a streamed chunk is
    # JSON, sometimes wrapped as {"bytes": "<base64>"}. Returned as a list of
    # decoded JSON documents so every family parses its own keys.
    def event_stream_payloads(raw)
      data = raw.to_s.b
      found = []
      offset = 0
      while offset + 12 <= data.bytesize
        total = data.byteslice(offset, 4).unpack1('N')
        break if total.nil? || total < 16 || offset + total > data.bytesize

        headers_length = data.byteslice(offset + 4, 4).unpack1('N')
        payload_start = offset + 12 + headers_length.to_i
        payload_end = offset + total - 4
        break if payload_end < payload_start

        payload = data.byteslice(payload_start, payload_end - payload_start)
        found.concat(decode_event_payload(payload))
        offset += total
      end
      found
    end

    def decode_event_payload(payload)
      text = payload.to_s.dup.force_encoding('UTF-8')
      return [] unless text.valid_encoding?

      parsed = JSON.parse(text)
      wrapped = parsed.is_a?(Hash) ? parsed['bytes'] : nil
      return decode_event_payload(Base64.decode64(wrapped)) if wrapped.is_a?(String)

      [parsed]
    rescue JSON::ParserError, ArgumentError
      []
    end

    # The OpenAI-style tool calls this plugin normalises everything to, so the
    # tool loop keeps working against any provider.
    def normalised_call(id, name, arguments)
      { 'id' => id.to_s, 'type' => 'function',
        'function' => { 'name' => name.to_s,
                        'arguments' => arguments.is_a?(String) ? arguments : arguments.to_json } }
    end

    # ---- OpenAI: the original protocol --------------------------------------

    module OpenAI
      module_function

      def name
        'openai'
      end

      def supports_tools?
        true
      end

      def supports_schema?
        true
      end

      def supports_embeddings?
        true
      end

      def url(endpoint, _model)
        Protocols.append_path(endpoint, 'chat/completions')
      end

      def headers(api_key, _endpoint)
        { 'Authorization' => "Bearer #{api_key}", 'Content-Type' => 'application/json' }
      end

      def body(messages, model:, temperature:, mode: :none, schema: nil, tools: nil,
               max_tokens: nil, stream: false)
        payload = { :model => model, :messages => messages, :temperature => temperature }
        payload[:stream] = true if stream
        payload[:max_tokens] = max_tokens if max_tokens.to_i.positive?
        format = format_for(mode, schema)
        payload[:response_format] = format if format
        payload[:tools] = Array(tools) if tools.present?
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

      # Modes this protocol can be asked for, most structured first.
      def modes(schema)
        schema ? %i[json_schema json_object none] : %i[json_object none]
      end

      def parse(body, model:, latency:)
        message = body.dig('choices', 0, 'message') || {}
        usage = body['usage'] || {}
        LlmClient::Response.new(
          :content => message['content'],
          :model => body['model'] || model,
          :prompt_tokens => usage['prompt_tokens'],
          :completion_tokens => usage['completion_tokens'],
          :latency_ms => latency,
          :tool_calls => message['tool_calls']
        )
      end

      def no_content?(response)
        response.content.nil? && Array(response.tool_calls).empty?
      end

      def deltas(chunk)
        found = []
        chunk.to_s.split("\n").each do |line|
          payload = payload_of(line)
          next if payload.nil?

          delta = payload.dig('choices', 0, 'delta', 'content')
          found << delta if delta.is_a?(String) && !delta.empty?
        end
        found
      end

      def payload_of(line)
        text = line.to_s.strip
        return nil if text.empty? || text.start_with?(':', 'event:')

        data = text.start_with?('data:') ? text[5..].to_s.strip : text
        return nil if data.empty? || data == '[DONE]'

        JSON.parse(data)
      rescue JSON::ParserError
        nil
      end

      def models_url(endpoint)
        Protocols.append_path(endpoint, 'models')
      end

      # A bare list, or rows keyed id or name: providers differ, and the tolerant
      # read keeps an unusual /models response usable.
      def parse_models(body)
        rows = if body.is_a?(Hash) && body['data'].is_a?(Array)
                 body['data']
               elsif body.is_a?(Array)
                 body
               else
                 []
               end
        rows.map do |row|
          case row
          when String then row
          when Hash then row['id'] || row['name']
          else ''
          end
        end.reject { |name| name.to_s.strip.empty? }
      end

      def embeddings_url(endpoint, _model)
        Protocols.append_path(endpoint, 'embeddings')
      end

      def embeddings_body(text, model)
        { :model => model, :input => text }.to_json
      end

      def parse_embeddings(body)
        values = body.dig('data', 0, 'embedding')
        values.is_a?(Array) ? values.map(&:to_f) : nil
      end
    end

    # ---- Anthropic native: POST {base}/messages -----------------------------
    #
    # Differences that matter: x-api-key instead of Bearer, a required
    # max_tokens, the system prompt as a top-level field rather than a message,
    # tool results as user content blocks, and content blocks in the reply.

    module Anthropic
      API_VERSION = '2023-06-01'

      module_function

      def name
        'anthropic'
      end

      def supports_tools?
        true
      end

      # No native structured output; the prompt asks for JSON and JsonReader
      # extracts it, which is what the :none mode already does everywhere.
      def supports_schema?
        false
      end

      # Anthropic has no embeddings endpoint at all. Retrieval and semantic
      # context are therefore unavailable on this protocol rather than silently
      # broken.
      def supports_embeddings?
        false
      end

      def url(endpoint, _model)
        Protocols.append_path(endpoint, 'messages')
      end

      def headers(api_key, _endpoint)
        { 'x-api-key' => api_key.to_s, 'anthropic-version' => API_VERSION,
          'Content-Type' => 'application/json' }
      end

      def body(messages, model:, temperature:, mode: :none, schema: nil, tools: nil,
               max_tokens: nil, stream: false)
        payload = {
          :model => model,
          :max_tokens => max_tokens.to_i.positive? ? max_tokens.to_i : 1024,
          :temperature => temperature,
          :messages => convert(messages)
        }
        payload[:stream] = true if stream
        system = system_text(messages)
        payload[:system] = system if system.present?
        payload[:tools] = tools.map { |tool| tool_definition(tool) } if tools.present?
        payload.to_json
      end

      def modes(_schema)
        %i[none]
      end

      def system_text(messages)
        parts = Array(messages).select { |message| Protocols.role_of(message) == 'system' }
                               .map { |message| Protocols.text_of(message) }
        parts.reject(&:empty?).join("\n\n")
      end

      # Roles are only user/assistant here, so a tool result becomes a user turn
      # carrying a tool_result block and an assistant tool call becomes a
      # tool_use block.
      def convert(messages)
        Array(messages).reject { |message| Protocols.role_of(message) == 'system' }
                      .map { |message| convert_one(message) }
      end

      def convert_one(message)
        role = Protocols.role_of(message)
        case role
        when 'tool' then tool_result_message(message)
        when 'assistant' then assistant_message(message)
        else { :role => 'user', :content => [{ :type => 'text', :text => Protocols.text_of(message) }] }
        end
      end

      def tool_result_message(message)
        { :role => 'user',
          :content => [{ :type => 'tool_result',
                         :tool_use_id => (message[:tool_call_id] || message['tool_call_id']).to_s,
                         :content => Protocols.text_of(message).to_s }] }
      end

      def assistant_message(message)
        blocks = []
        text = Protocols.text_of(message)
        blocks << { :type => 'text', :text => text } unless text.empty?
        Array(message[:tool_calls] || message['tool_calls']).each do |call|
          function = call['function'] || call[:function] || {}
          blocks << { :type => 'tool_use', :id => call['id'] || call[:id],
                      :name => function['name'] || function[:name],
                      :input => parse_arguments(function['arguments'] || function[:arguments]) }
        end
        blocks << { :type => 'text', :text => '' } if blocks.empty?
        { :role => 'assistant', :content => blocks }
      end

      def parse_arguments(raw)
        return raw if raw.is_a?(Hash)
        return {} if raw.to_s.strip.empty?

        parsed = JSON.parse(raw.to_s)
        parsed.is_a?(Hash) ? parsed : {}
      rescue JSON::ParserError
        {}
      end

      def tool_definition(tool)
        function = tool['function'] || tool[:function] || {}
        { :name => function['name'] || function[:name],
          :description => function['description'] || function[:description],
          :input_schema => function['parameters'] || function[:parameters] || { 'type' => 'object', 'properties' => {} } }
      end

      def parse(body, model:, latency:)
        blocks = Array(body['content'])
        text = blocks.select { |block| block['type'] == 'text' }
                     .map { |block| block['text'].to_s }.join
        calls = blocks.select { |block| block['type'] == 'tool_use' }.map do |block|
          Protocols.normalised_call(block['id'], block['name'], block['input'] || {})
        end
        usage = body['usage'] || {}
        LlmClient::Response.new(
          :content => text.empty? ? nil : text,
          :model => body['model'] || model,
          :prompt_tokens => usage['input_tokens'],
          :completion_tokens => usage['output_tokens'],
          :latency_ms => latency,
          :tool_calls => calls.empty? ? nil : calls
        )
      end

      def no_content?(response)
        response.content.nil? && Array(response.tool_calls).empty?
      end

      # Streams text_delta events. Tool use arrives as input_json_delta, which the
      # streaming path does not use: the panel streams answers, and an analysis
      # that needs tools uses the blocking call.
      def deltas(chunk)
        found = []
        chunk.to_s.split("\n").each do |line|
          payload = OpenAI.payload_of(line)
          next if payload.nil?

          delta = payload['delta'] || {}
          text = delta['text']
          found << text if payload['type'] == 'content_block_delta' && text.is_a?(String) && !text.empty?
        end
        found
      end

      def models_url(endpoint)
        Protocols.append_path(endpoint, 'models')
      end

      def parse_models(body)
        rows = body.is_a?(Hash) ? body['data'] : body
        Array(rows).map { |row| row.is_a?(Hash) ? row['id'] : row }.reject { |name| name.to_s.strip.empty? }
      end

      # Anthropic has no embeddings endpoint at all, so retrieval is unavailable
      # on this protocol instead of failing at request time.
      def embeddings_url(_endpoint, _model)
        nil
      end
    end

    # ---- Gemini native: POST {base}/models/{model}:generateContent -----------

    module Gemini
      module_function

      def name
        'gemini'
      end

      def supports_tools?
        true
      end

      def supports_schema?
        false
      end

      def supports_embeddings?
        true
      end

      # The model is part of the path, so the URL can only be built with it.
      def url(endpoint, model)
        base = endpoint.to_s.chomp('/')
        "#{base}/models/#{model}:generateContent"
      end

      def stream_url(endpoint, model)
        base = endpoint.to_s.chomp('/')
        "#{base}/models/#{model}:streamGenerateContent?alt=sse"
      end

      # Gemini takes the key as a header with the native API, which keeps it out
      # of the URL and out of proxy logs.
      def headers(api_key, _endpoint)
        { 'x-goog-api-key' => api_key.to_s, 'Content-Type' => 'application/json' }
      end

      def body(messages, model:, temperature:, mode: :none, schema: nil, tools: nil,
               max_tokens: nil, stream: false)
        config = { :temperature => temperature }
        config[:responseMimeType] = 'application/json' if %i[json_schema json_object].include?(mode)
        config[:maxOutputTokens] = max_tokens.to_i if max_tokens.to_i.positive?

        payload = { :contents => convert(messages), :generationConfig => config }
        system = system_text(messages)
        payload[:systemInstruction] = { :parts => [{ :text => system }] } if system.present?
        payload[:tools] = [{ :functionDeclarations => tools.map { |tool| function_declaration(tool) } }] if tools.present?
        payload.to_json
      end

      def modes(schema)
        schema ? %i[json_schema none] : %i[json_object none]
      end

      def system_text(messages)
        Array(messages).select { |message| Protocols.role_of(message) == 'system' }
                       .map { |message| Protocols.text_of(message) }
                       .reject(&:empty?).join("\n\n")
      end

      # assistant becomes "model", and a tool result becomes a user turn carrying
      # a functionResponse part.
      def convert(messages)
        Array(messages).reject { |message| Protocols.role_of(message) == 'system' }
                      .map { |message| convert_one(message) }
      end

      def convert_one(message)
        role = Protocols.role_of(message)
        case role
        when 'tool' then function_response(message)
        when 'assistant' then assistant_content(message)
        else { :role => 'user', :parts => [{ :text => Protocols.text_of(message) }] }
        end
      end

      def function_response(message)
        { :role => 'user',
          :parts => [{ :functionResponse => {
            :name => (message[:name] || message['name']).to_s,
            :response => { :result => Protocols.text_of(message).to_s }
          } }] }
      end

      def assistant_content(message)
        parts = []
        text = Protocols.text_of(message)
        parts << { :text => text } unless text.empty?
        Array(message[:tool_calls] || message['tool_calls']).each do |call|
          function = call['function'] || call[:function] || {}
          parts << { :functionCall => { :name => function['name'] || function[:name],
                                        :args => Anthropic.parse_arguments(function['arguments'] || function[:arguments]) } }
        end
        parts << { :text => '' } if parts.empty?
        { :role => 'model', :parts => parts }
      end

      def function_declaration(tool)
        function = tool['function'] || tool[:function] || {}
        parameters = function['parameters'] || function[:parameters] || { 'type' => 'object', 'properties' => {} }
        { :name => function['name'] || function[:name],
          :description => function['description'] || function[:description],
          :parameters => sanitise_schema(parameters) }
      end

      # Gemini rejects additionalProperties and a few OpenAI-schema keys, so the
      # schema is reduced to what it accepts instead of failing the request.
      def sanitise_schema(schema)
        return schema unless schema.is_a?(Hash)

        schema.each_with_object({}) do |(key, value), result|
          next if %w[additionalProperties strict $schema].include?(key.to_s)

          result[key] = sanitise_value(value)
        end
      end

      def sanitise_value(value)
        case value
        when Hash then sanitise_schema(value)
        when Array then value.map { |item| sanitise_value(item) }
        else value
        end
      end

      def parse(body, model:, latency:)
        candidate = Array(body['candidates']).first || {}
        parts = Array(candidate.dig('content', 'parts'))
        text = parts.map { |part| part['text'] }.compact.join
        calls = parts.select { |part| part['functionCall'] }.map do |part|
          call = part['functionCall']
          Protocols.normalised_call("gemini_#{call['name']}", call['name'], call['args'] || {})
        end
        usage = body['usageMetadata'] || {}
        LlmClient::Response.new(
          :content => text.empty? ? nil : text,
          :model => body['modelVersion'] || model,
          :prompt_tokens => usage['promptTokenCount'],
          :completion_tokens => usage['candidatesTokenCount'],
          :latency_ms => latency,
          :tool_calls => calls.empty? ? nil : calls
        )
      end

      def no_content?(response)
        response.content.nil? && Array(response.tool_calls).empty?
      end

      def deltas(chunk)
        found = []
        chunk.to_s.split("\n").each do |line|
          payload = OpenAI.payload_of(line)
          next if payload.nil?

          parts = Array(payload.dig('candidates', 0, 'content', 'parts'))
          parts.each do |part|
            text = part['text']
            found << text if text.is_a?(String) && !text.empty?
          end
        end
        found
      end

      def models_url(endpoint)
        Protocols.append_path(endpoint, 'models')
      end

      def parse_models(body)
        Array(body['models']).map do |row|
          row['name'].to_s.split('/').last.to_s
        end.reject(&:empty?)
      end

      def embeddings_url(endpoint, model)
        base = endpoint.to_s.chomp('/')
        "#{base}/models/#{model}:embedContent"
      end

      def embeddings_body(text, _model)
        { :content => { :parts => [{ :text => text }] } }.to_json
      end

      def parse_embeddings(body)
        values = body.dig('embedding', 'values')
        values.is_a?(Array) ? values.map(&:to_f) : nil
      end
    end
    # ---- Cohere native: POST {base}/v2/chat --------------------------------
    #
    # v2 is the current chat API: bearer auth like OpenAI, but a different path,
    # content-block replies and a usage shape under usage.tokens.

    module Cohere
      module_function

      def name
        'cohere'
      end

      def supports_tools?
        true
      end

      def supports_schema?
        true
      end

      def supports_embeddings?
        true
      end

      # The endpoint is normally https://api.cohere.com, so the version segment
      # is added here; a pasted .../v2 is left alone rather than doubled.
      def url(endpoint, _model)
        base = endpoint.to_s.chomp('/')
        return "#{base}/chat" if base.end_with?('/v2')

        "#{base}/v2/chat"
      end

      def headers(api_key, _endpoint)
        { 'Authorization' => "Bearer #{api_key}", 'Content-Type' => 'application/json' }
      end

      def body(messages, model:, temperature:, mode: :none, schema: nil, tools: nil,
               max_tokens: nil, stream: false)
        payload = { :model => model, :messages => convert(messages), :temperature => temperature }
        payload[:stream] = true if stream
        payload[:max_tokens] = max_tokens.to_i if max_tokens.to_i.positive?
        payload[:response_format] = response_format(schema) if %i[json_schema json_object].include?(mode)
        payload[:tools] = Array(tools).map { |tool| tool_definition(tool) } if tools.present?
        payload.to_json
      end

      def modes(schema)
        schema ? %i[json_schema json_object none] : %i[json_object none]
      end

      def response_format(schema)
        return { :type => 'json_object' } if schema.nil?

        { :type => 'json_object', :schema => schema }
      end

      def convert(messages)
        Array(messages).map do |message|
          role = Protocols.role_of(message)
          text = Protocols.text_of(message)
          if role == 'tool'
            { :role => 'tool',
              :tool_call_id => (message[:tool_call_id] || message['tool_call_id']).to_s,
              :content => [{ :type => 'text', :text => text }] }
          elsif role == 'assistant'
            assistant_message(message, text)
          else
            { :role => role.empty? ? 'user' : role, :content => text }
          end
        end
      end

      def assistant_message(message, text)
        calls = Array(message[:tool_calls] || message['tool_calls'])
        return { :role => 'assistant', :content => text } if calls.empty?

        { :role => 'assistant',
          :tool_calls => calls.map do |call|
            function = call['function'] || call[:function] || {}
            { :id => call['id'] || call[:id], :type => 'function',
              :function => { :name => function['name'] || function[:name],
                             :arguments => function['arguments'] || function[:arguments] } }
          end }
      end

      def tool_definition(tool)
        function = tool['function'] || tool[:function] || {}
        { :type => 'function',
          :function => { :name => function['name'] || function[:name],
                         :description => function['description'] || function[:description],
                         :parameters => function['parameters'] || function[:parameters] || {} } }
      end

      # content is a list of blocks; usage counts live under usage.tokens.
      def parse(body, model:, latency:)
        message = body['message'] || {}
        text = Array(message['content']).select { |block| block['type'] == 'text' }
                                       .map { |block| block['text'].to_s }.join
        calls = Array(message['tool_calls']).map do |call|
          function = call['function'] || {}
          Protocols.normalised_call(call['id'], function['name'], function['arguments'])
        end
        tokens = (body['usage'] || {})['tokens'] || {}
        LlmClient::Response.new(
          :content => text.empty? ? nil : text,
          :model => body['model'] || model,
          :prompt_tokens => tokens['input_tokens'],
          :completion_tokens => tokens['output_tokens'],
          :latency_ms => latency,
          :tool_calls => calls.empty? ? nil : calls
        )
      end

      def no_content?(response)
        response.content.nil? && Array(response.tool_calls).empty?
      end

      # content-delta events carry the fragment at delta.message.content.text.
      def deltas(chunk)
        found = []
        chunk.to_s.split("\n").each do |line|
          payload = OpenAI.payload_of(line)
          next if payload.nil?

          text = payload.dig('delta', 'message', 'content', 'text')
          found << text if payload['type'] == 'content-delta' && text.is_a?(String) && !text.empty?
        end
        found
      end

      def base_of(endpoint)
        base = endpoint.to_s.chomp('/')
        base.end_with?('/v2') ? base[0..-4].to_s.chomp('/') : base
      end

      def models_url(endpoint)
        "#{base_of(endpoint)}/v1/models"
      end

      def parse_models(body)
        Array(body['models']).map { |row| row['name'] }.reject { |name| name.to_s.strip.empty? }
      end

      def embeddings_url(endpoint, _model)
        "#{base_of(endpoint)}/v2/embed"
      end

      def embeddings_body(text, model)
        { :model => model, :texts => [text], :input_type => 'search_document',
          :embedding_types => ['float'] }.to_json
      end

      def parse_embeddings(body)
        values = body.dig('embeddings', 'float', 0)
        values.is_a?(Array) ? values.map(&:to_f) : nil
      end
    end

    # ---- Vertex AI: Gemini's body, Google Cloud's auth and path --------------
    #
    # Same request and response shape as Gemini, so the body, parsing and stream
    # handling are delegated rather than duplicated. What differs is the URL
    # (projects/.../locations/.../publishers/google/models/...) and the
    # credential: a Google OAuth access token, not an API key.

    module Vertex
      module_function

      def name
        'vertex'
      end

      def supports_tools?
        true
      end

      def supports_schema?
        false
      end

      def supports_embeddings?
        true
      end

      def url(endpoint, model)
        base = endpoint.to_s.chomp('/')
        return "#{base}/#{model}:generateContent" if base.include?('/publishers/google/models')

        "#{base}/models/#{model}:generateContent"
      end

      def stream_url(endpoint, model)
        "#{url(endpoint, model).sub(':generateContent', ':streamGenerateContent')}?alt=sse"
      end

      def headers(api_key, _endpoint)
        { 'Authorization' => "Bearer #{api_key}", 'Content-Type' => 'application/json' }
      end

      def body(messages, **options)
        Gemini.body(messages, **options)
      end

      def modes(schema)
        Gemini.modes(schema)
      end

      def parse(body, model:, latency:)
        Gemini.parse(body, :model => model, :latency => latency)
      end

      def no_content?(response)
        Gemini.no_content?(response)
      end

      def deltas(chunk)
        Gemini.deltas(chunk)
      end

      def models_url(endpoint)
        base = endpoint.to_s.chomp('/')
        base.include?('/models') ? base.split('/models').first.to_s : base
      end

      def parse_models(body)
        Array(body['models']).map { |row| row['name'].to_s.split('/').last.to_s }.reject(&:empty?)
      end

      # Vertex embeds through :predict, not Gemini's :embedContent.
      def embeddings_url(endpoint, model)
        base = endpoint.to_s.chomp('/')
        prefix = base.include?('/publishers/google/models') ? base.split('/publishers/google/models').first.to_s : base
        "#{prefix}/publishers/google/models/#{model}:predict"
      end

      def embeddings_body(text, _model)
        { :instances => [{ :content => text }] }.to_json
      end

      def parse_embeddings(body)
        values = body.dig('predictions', 0, 'embeddings', 'values')
        return values.map(&:to_f) if values.is_a?(Array)

        legacy = body.dig('predictions', 0, 'embeddings')
        legacy.is_a?(Array) ? legacy.map(&:to_f) : nil
      end
    end

    # ---- AWS Bedrock: SigV4-signed /model/{id}/invoke ------------------------
    #
    # Bedrock has no bearer token: every request is signed with AWS SigV4, and
    # the body shape depends on the model family. Claude on Bedrock speaks the
    # Anthropic shape, so that family reuses the Anthropic adapter; the other
    # families are refused with a clear message instead of being sent a body
    # they cannot read.

    module Bedrock
      SERVICE = 'bedrock'.freeze
      ANTHROPIC_VERSION = 'bedrock-2023-05-31'.freeze

      module_function

      def name
        'bedrock'
      end

      def supports_schema?
        false
      end

      def supports_embeddings?
        false
      end

      def url(endpoint, model)
        "#{endpoint.to_s.chomp('/')}/model/#{model}/invoke"
      end

      # Every family can stream; what differs is the payload inside each binary
      # event, which deltas reads per family.
      def stream_url(endpoint, model)
        "#{endpoint.to_s.chomp('/')}/model/#{model}/invoke-with-response-stream"
      end

      def anthropic_family?(model)
        model.to_s.start_with?('anthropic.')
      end

      def titan_family?(model)
        model.to_s.start_with?('amazon.titan')
      end

      def llama_family?(model)
        model.to_s.start_with?('meta.llama')
      end

      def mistral_family?(model)
        model.to_s.start_with?('mistral.')
      end

      def cohere_family?(model)
        model.to_s.start_with?('cohere.')
      end

      # Bedrock's Converse API is family-agnostic: `toolConfig` in, `toolUse`
      # blocks out. Llama and Mistral support it, so their tool calls are native
      # and no prompt is bent to carry a JSON envelope. Titan Text has no tool
      # support at all upstream, so it keeps the envelope; Cohere keeps its own
      # `tools` field on invoke, which already works and needs no change.
      CONVERSE_FAMILIES = %i[llama mistral].freeze

      def converse_enabled?
        RedmineSensei.settings['bedrock_converse_tools'].to_s != '0'
      end

      # Streaming keeps the invoke path: Converse streams a different event shape,
      # and every streaming caller here is a chat surface with no tools.
      def converse?(model, tools, stream: false)
        return false if stream
        return false unless converse_enabled?
        return false if Array(tools).empty?

        CONVERSE_FAMILIES.include?(family_of(model))
      end

      def converse_url(endpoint, model)
        "#{endpoint.to_s.chomp('/')}/model/#{model}/converse"
      end

      # The adapter owns the path, and Converse and Invoke disagree on it, so the
      # client asks rather than assuming.
      def request_target(endpoint, model, tools = nil, stream: false)
        return converse_url(endpoint, model) if converse?(model, tools, :stream => stream)

        url(endpoint, model)
      end

      def native_tools?(model)
        return true if CONVERSE_FAMILIES.include?(family_of(model)) && converse_enabled?

        %i[anthropic cohere].include?(family_of(model))
      end

      def emulated_tools?(model)
        return false unless RedmineSensei.settings['bedrock_envelope_tools'].to_s != '0'
        return false if CONVERSE_FAMILIES.include?(family_of(model)) && converse_enabled?

        %i[titan llama mistral].include?(family_of(model))
      end

      def supports_tools?(model = nil)
        return true if model.nil?

        native_tools?(model) || emulated_tools?(model)
      end

      ENVELOPE_INSTRUCTIONS = 'You may use a tool. To call one, reply with only JSON: ' \
                              '{"tool": "<name>", "arguments": {...}} and nothing else. ' \
                              'When no tool is needed, answer normally in plain text. ' \
                              'Tools available:'.freeze

      def family_of(model)
        return :anthropic if anthropic_family?(model)
        return :titan if titan_family?(model)
        return :llama if llama_family?(model)
        return :mistral if mistral_family?(model)
        return :cohere if cohere_family?(model)

        nil
      end

      # Each family has its own body. Titan and Llama and Mistral take a single
      # prompt string, Cohere takes a message, and tool calling is only reliable
      # on Claude, so the other families report it unavailable instead of
      # pretending.
      def body(messages, model:, temperature:, max_tokens: nil, tools: nil, mode: :none,
               schema: nil, stream: false, **_ignored)
        case family_of(model)
        when :anthropic
          parsed = JSON.parse(Anthropic.body(messages, :model => model, :temperature => temperature,
                                                        :max_tokens => max_tokens, :tools => tools,
                                                        :mode => mode, :schema => schema,
                                                        :stream => stream))
          parsed['anthropic_version'] = ANTHROPIC_VERSION
          parsed.to_json
        when :titan
          { :inputText => prompt_with_tools(messages, tools, max_tokens),
            :textGenerationConfig => {
              :maxTokenCount => max_tokens.to_i.positive? ? max_tokens.to_i : 512,
              :temperature => temperature
            } }.to_json
        when :llama
          return converse_body(messages, tools, max_tokens, temperature) if converse?(model, tools)

          { :prompt => prompt_with_tools(messages, tools, max_tokens),
            :max_gen_len => max_tokens.to_i.positive? ? max_tokens.to_i : 512,
            :temperature => temperature }.to_json
        when :mistral
          return converse_body(messages, tools, max_tokens, temperature) if converse?(model, tools)

          { :prompt => prompt_with_tools(messages, tools, max_tokens),
            :max_tokens => max_tokens.to_i.positive? ? max_tokens.to_i : 512,
            :temperature => temperature }.to_json
        when :cohere
          payload = { :message => prompt_of(messages),
                      :max_tokens => max_tokens.to_i.positive? ? max_tokens.to_i : 512,
                      :temperature => temperature }
          payload[:tools] = tools.map { |tool| cohere_tool(tool) } if tools.present?
          payload.to_json
        else
          raise LlmClient::ConfigurationError,
                "Bedrock model #{model} is not a family this adapter knows: " \
                'expected anthropic.*, amazon.titan*, meta.llama*, mistral.* or cohere.*'
        end
      end

      # Converse request shape: a role-tagged message array, the system turns
      # hoisted, and the tools as toolSpec entries. Bedrock normalises this for
      # every family that supports tool use, so no family-specific key appears here.
      def converse_body(messages, tools, max_tokens, temperature)
        system = Array(messages).select { |message| Protocols.role_of(message) == 'system' }
        turns = Array(messages).reject { |message| Protocols.role_of(message) == 'system' }

        payload = {
          :messages => turns.map do |message|
            role = Protocols.role_of(message) == 'assistant' ? 'assistant' : 'user'
            { :role => role, :content => [{ :text => Protocols.text_of(message) }] }
          end,
          :inferenceConfig => { :maxTokens => max_tokens.to_i.positive? ? max_tokens.to_i : 512,
                                :temperature => temperature }
        }
        payload[:system] = system.map { |message| { :text => Protocols.text_of(message) } } if system.any?
        payload[:toolConfig] = { :tools => Array(tools).map { |tool| { :toolSpec => tool_spec(tool) } } }
        payload.to_json
      end

      def tool_spec(tool)
        function = tool_function(tool)
        schema = function['parameters']
        schema = { 'type' => 'object', 'properties' => {} } unless schema.is_a?(Hash) && schema.any?
        { :name => function['name'].to_s,
          :description => function['description'].to_s,
          :inputSchema => { :json => schema } }
      end

      # Converse replies with content blocks; text and toolUse live side by side, so
      # one answer can both explain itself and call a tool.
      def parse_converse(body, model:, latency:)
        parts = Array(body.dig('output', 'message', 'content'))
        text = parts.map { |part| part['text'] }.compact.join
        calls = parts.filter_map do |part|
          use = part['toolUse']
          next nil unless use.is_a?(Hash)

          Protocols.normalised_call(use['toolUseId'], use['name'], use['input'] || {})
        end
        usage = body['usage'] || {}

        LlmClient::Response.new(:content => text.empty? ? nil : text, :model => model,
                                :prompt_tokens => usage['inputTokens'],
                                :completion_tokens => usage['outputTokens'],
                                :latency_ms => latency,
                                :tool_calls => calls.empty? ? nil : calls)
      end

      # Titan keeps the envelope: the prompt lists the tools as JSON Schema and the
      # reply is read back by parse. Llama and Mistral only reach here when Converse
      # is turned off in the settings.
      def prompt_with_tools(messages, tools, _max_tokens)
        base = prompt_of(messages)
        return base if Array(tools).empty?

        listing = Array(tools).map { |tool| tool_function(tool) }.to_json
        "#{base}\n\n#{ENVELOPE_INSTRUCTIONS}\n#{listing}"
      end

      def tool_function(tool)
        function = tool['function'] || tool[:function] || tool
        { 'name' => function['name'] || function[:name],
          'description' => function['description'] || function[:description],
          'parameters' => function['parameters'] || function[:parameters] || {} }
      end

      # The envelope is only honoured when the whole reply is that JSON object,
      # so a normal answer that happens to contain braces is not mistaken for a
      # tool call.
      def envelope_call(text)
        trimmed = text.to_s.strip
        return nil unless trimmed.start_with?('{') && trimmed.end_with?('}')

        parsed = JSON.parse(trimmed)
        return nil unless parsed.is_a?(Hash) && parsed['tool'].is_a?(String)

        Protocols.normalised_call('call_envelope', parsed['tool'], parsed['arguments'] || {})
      rescue JSON::ParserError
        nil
      end

      # Cohere on Bedrock declares tools as name + parameter_definitions rather
      # than a JSON Schema object.
      def cohere_tool(tool)
        function = tool['function'] || tool[:function] || {}
        properties = function['parameters'].is_a?(Hash) ? function['parameters']['properties'] : nil
        definitions = {}
        Array(properties&.keys).each do |name|
          spec = properties[name] || {}
          definitions[name] = { :description => spec['description'].to_s,
                                :type => spec['type'].to_s,
                                :required => Array(function['parameters']['required']).include?(name) }
        end
        { :name => function['name'] || function[:name],
          :description => function['description'] || function[:description],
          :parameter_definitions => definitions }
      end

      # The single-prompt families have no message array, so the conversation is
      # flattened with the role in front of each turn.
      def prompt_of(messages)
        Array(messages).map do |message|
          role = Protocols.role_of(message)
          label = role.empty? ? 'user' : role
          "#{label}: #{Protocols.text_of(message)}"
        end.reject { |line| line.end_with?(': ') }.join("\n")
      end

      def parse(body, model:, latency:)
        return parse_converse(body, :model => model, :latency => latency) if
          body.is_a?(Hash) && body['output'].is_a?(Hash)

        case family_of(model)
        when :anthropic then Anthropic.parse(body, :model => model, :latency => latency)
        when :titan
          usage = body['inputTextTokenCount']
          text = Array(body['results']).map { |row| row['outputText'] }.join
          envelope = envelope_call(text)
          LlmClient::Response.new(
            :content => envelope ? nil : (text.empty? ? nil : text),
            :model => model, :prompt_tokens => usage,
            :completion_tokens => body.dig('results', 0, 'tokenCount'), :latency_ms => latency,
            :tool_calls => envelope ? [envelope] : nil
          )
        when :llama
          text = body['generation'].to_s
          envelope = envelope_call(text)
          LlmClient::Response.new(
            :content => envelope ? nil : (text.empty? ? nil : text), :model => model,
            :prompt_tokens => body['prompt_token_count'],
            :completion_tokens => body['generation_token_count'], :latency_ms => latency,
            :tool_calls => envelope ? [envelope] : nil
          )
        when :mistral
          text = body.dig('outputs', 0, 'text').to_s
          usage = body['usage'] || {}
          envelope = envelope_call(text)
          LlmClient::Response.new(
            :content => envelope ? nil : (text.empty? ? nil : text), :model => model,
            :prompt_tokens => usage['input_tokens'],
            :completion_tokens => usage['output_tokens'], :latency_ms => latency,
            :tool_calls => envelope ? [envelope] : nil
          )
        when :cohere
          text = body['text'].to_s
          LlmClient::Response.new(:content => text.empty? ? nil : text, :model => model,
                                  :latency_ms => latency)
        else
          raise LlmClient::ConfigurationError, "Bedrock model #{model} has no parser in this adapter"
        end
      end

      def no_content?(response)
        response.content.nil? && Array(response.tool_calls).empty?
      end

      # Claude streams Anthropic SSE; the other families stream the same text
      # keys as their blocking replies, wrapped in a binary event stream.
      def deltas(chunk)
        raw = chunk.to_s
        return Anthropic.deltas(raw) if raw.include?('content_block_delta')

        payloads = Protocols.event_stream_payloads(raw)
        payloads = [JSON.parse(raw)] if payloads.empty?
        payloads.flat_map { |payload| delta_of(payload) }
      rescue JSON::ParserError
        []
      end

      def delta_of(payload)
        return [] unless payload.is_a?(Hash)

        text = payload['generation'] || payload['text'] ||
               payload.dig('outputs', 0, 'text') || payload['outputText'] ||
               Array(payload['results']).map { |row| row['outputText'] }.join
        text = payload.dig('delta', 'text') if text.to_s.empty?
        text.to_s.empty? ? [] : [text]
      end

      def models_url(_endpoint)
        nil
      end

      def credentials
        {
          :access_key => RedmineSensei.aws_access_key,
          :secret_key => RedmineSensei.aws_secret_key,
          :session_token => RedmineSensei.aws_session_token
        }
      end

      def region_of(endpoint)
        configured = RedmineSensei.aws_region
        return configured if configured.present?

        host = endpoint.to_s.split('//').last.to_s.split('/').first.to_s
        return '' unless host.start_with?('bedrock-runtime.')

        host.split('bedrock-runtime.').last.to_s.split('.').first.to_s
      end

      # SigV4 for a POST with an already-built body. Called by LlmClient after
      # the body is assigned, because the payload hash must cover it.
      def sign(request, uri)
        creds = credentials
        if creds[:access_key].empty? || creds[:secret_key].empty?
          raise LlmClient::ConfigurationError,
                'Bedrock needs an AWS access key and secret key in the plugin settings'
        end

        region = region_of(uri.host.to_s.empty? ? '' : "https://#{uri.host}")
        raise LlmClient::ConfigurationError, 'Bedrock needs an AWS region' if region.empty?

        now = Time.now.utc
        stamp = now.strftime('%Y%m%dT%H%M%SZ')
        date = now.strftime('%Y%m%d')
        payload_hash = Digest::SHA256.hexdigest(request.body.to_s)

        request['x-amz-date'] = stamp
        request['x-amz-content-sha256'] = payload_hash
        request['x-amz-security-token'] = creds[:session_token] if creds[:session_token].present?

        signed = signed_headers(request)
        canonical = [
          'POST', uri.path.to_s.empty? ? '/' : uri.path, '',
          canonical_headers(request, signed), signed.join(';'), payload_hash
        ].join("\n")
        scope = "#{date}/#{region}/#{SERVICE}/aws4_request"
        to_sign = ['AWS4-HMAC-SHA256', stamp, scope, Digest::SHA256.hexdigest(canonical)].join("\n")

        signature = hex_hmac(signing_key(creds[:secret_key], date, region), to_sign)
        request['authorization'] =
          "AWS4-HMAC-SHA256 Credential=#{creds[:access_key]}/#{scope}, " \
          "SignedHeaders=#{signed.join(';')}, Signature=#{signature}"
        request
      end

      # A fixed allowlist: Net::HTTP adds accept, accept-encoding and user-agent,
      # and signing headers the caller never set makes the signature depend on
      # the HTTP library version.
      SIGNED = %w[content-type host x-amz-content-sha256 x-amz-date x-amz-security-token].freeze

      def signed_headers(request)
        names = []
        request.each_name { |key| names << key.downcase }
        (names & SIGNED).sort
      end

      def canonical_headers(request, names)
        names.map { |key| "#{key}:#{request[key].to_s.strip}" }.join("\n") + "\n"
      end

      def signing_key(secret, date, region)
        k_date = OpenSSL::HMAC.digest('SHA256', "AWS4#{secret}", date)
        k_region = OpenSSL::HMAC.digest('SHA256', k_date, region)
        k_service = OpenSSL::HMAC.digest('SHA256', k_region, SERVICE)
        OpenSSL::HMAC.digest('SHA256', k_service, 'aws4_request')
      end

      def hex_hmac(key, data)
        OpenSSL::HMAC.hexdigest('SHA256', key, data)
      end
    end
  end
end
