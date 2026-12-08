# frozen_string_literal: true

module RedmineSensei
  # Client side of MCP: connects to an external MCP server over its streamable
  # HTTP transport, lists its tools and exposes them to Sensei's tool loop under
  # a namespaced name.
  #
  # Two rules keep this safe. Nothing is fetched at boot — a provider that is
  # down must not stop Redmine from starting — and every discovered tool is
  # registered read-only, because Sensei's loop refuses anything else and a
  # remote server cannot be trusted to keep that promise.
  class McpClient
    MAX_TOOLS = 50
    DEFAULT_PREFIX = 'mcp__'
    DEFAULT_CACHE_MINUTES = 10
    CACHE_KEY = 'redmine_sensei/mcp_client/tools'

    class Error < StandardError; end

    class << self
      def url
        from_env = ENV['REDMINE_SENSEI_MCP_URL'].to_s.strip
        return from_env if from_env.present?

        RedmineSensei.settings['mcp_client_url'].to_s.strip
      end

      def token
        from_env = ENV['REDMINE_SENSEI_MCP_TOKEN'].to_s.strip
        return from_env if from_env.present?

        RedmineSensei.decrypt_api_key(RedmineSensei.settings['mcp_client_token'].to_s.strip)
      end

      def enabled?
        RedmineSensei.settings['mcp_client_enabled'].to_s == '1' && url.present?
      end

      # Tool names carry the server prefix so a remote tool can never shadow a
      # built-in one, and so the loop can tell where a call must go.
      # The prefix and the cache lifetime are settings, not constants: a prefix is
      # a naming convention the operator owns.
      def prefix
        value = RedmineSensei.settings['mcp_client_prefix'].to_s.strip
        value.empty? ? DEFAULT_PREFIX : value
      end

      def cache_minutes
        value = RedmineSensei.settings['mcp_client_cache_minutes'].to_i
        value.positive? ? value : DEFAULT_CACHE_MINUTES
      end

      def read_only?
        RedmineSensei.settings['mcp_client_read_only'].to_s != '0'
      end

      def qualified_name(tool_name)
        "#{prefix}#{tool_name}"
      end

      def remote_name(qualified)
        text = qualified.to_s
        marker = prefix
        text.start_with?(marker) ? text[marker.length..].to_s : nil
      end

      def tools(refresh: false)
        return [] unless enabled?

        Rails.cache.delete(CACHE_KEY) if refresh
        cached = Rails.cache.read(CACHE_KEY)
        return cached if cached.is_a?(Array)

        fetched = fetch_tools
        Rails.cache.write(CACHE_KEY, fetched, :expires_in => cache_minutes.minutes)
        fetched
      end

      def reset!
        Rails.cache.delete(CACHE_KEY)
      end

      # Registers the discovered tools so a skill can name them. Called from the
      # same place the built-ins are registered; failures are logged and skipped,
      # never raised, because a plugin must not break boot over a remote server.
      def register_tools!
        return 0 unless enabled?

        registered = 0
        tools.first(MAX_TOOLS).each do |tool|
          name = qualified_name(tool['name'])
          Tools.register(name, :description => tool['description'].to_s,
                               :parameters => tool['inputSchema'] || {},
                               :read_only => read_only?,
                               :handler => handler_for(tool['name']))
          registered += 1
        end
        registered
      rescue StandardError => e
        Rails.logger.warn("redmine_sensei: could not register MCP client tools: #{e.class}: #{e.message}")
        0
      end

      def handler_for(remote)
        lambda do |_context, arguments|
          call_tool(remote, arguments)
        end
      end

      def call_tool(name, arguments = {})
        result = request('tools/call', 'name' => name.to_s, 'arguments' => arguments || {})
        text = result.dig('content') || result
        render_result(text)
      end

      def fetch_tools
        result = request('tools/list', {})
        list = result['tools']
        list.is_a?(Array) ? list.select { |tool| tool.is_a?(Hash) && tool['name'].is_a?(String) } : []
      end

      # Content blocks come back as [{type: text, text: ...}], which the model
      # reads best as plain text.
      def render_result(content)
        return content if content.is_a?(String)

        Array(content).map do |block|
          next block.to_s unless block.is_a?(Hash)

          block['text'] || block['data'] || block.to_json
        end.join("\n")
      end

      def request(method, params)
        target = url
        raise Error, 'no MCP client URL configured' if target.empty?

        response = post(target, rpc_body(method, params), 1)
        raise Error, "MCP server answered #{response.code}" unless response.is_a?(Net::HTTPSuccess)

        payload = parse_response(response.body)
        raise Error, payload['error'].to_s if payload['error']

        payload['result'] || {}
      end

      def rpc_body(method, params)
        { :jsonrpc => '2.0', :id => 1, :method => method, :params => params }.to_json
      end

      def post(target, body, redirects_left)
        uri = URI.parse(target)
        request = Net::HTTP::Post.new(uri.request_uri)
        headers.each { |key, value| request[key] = value }
        request.body = body
        response = http_for(uri).request(request)

        if response.is_a?(Net::HTTPRedirection) && redirects_left.positive?
          location = response['location'].to_s
          return post(location, body, redirects_left - 1) if location.start_with?('http')
        end

        response
      end

      def headers
        base = { 'Content-Type' => 'application/json',
                 'Accept' => 'application/json, text/event-stream' }
        key = token
        base['Authorization'] = "Bearer #{key}" unless key.empty?
        base
      end

      def http_for(uri)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == 'https'
        http.open_timeout = timeout
        http.read_timeout = timeout
        http
      end

      def timeout
        value = RedmineSensei.settings['mcp_client_timeout'].to_i
        value.positive? ? value : 5
      end

      # The transport may answer JSON or an SSE stream; both carry one JSON-RPC
      # document per event.
      def parse_response(body)
        text = body.to_s.strip
        return JSON.parse(text) if text.start_with?('{')

        text.split("\n").each do |line|
          stripped = line.strip
          next unless stripped.start_with?('data:')

          candidate = stripped[5..].to_s.strip
          next if candidate.empty? || candidate == '[DONE]'

          parsed = JSON.parse(candidate)
          return parsed if parsed.is_a?(Hash) && (parsed.key?('result') || parsed.key?('error'))
        end
        {}
      rescue JSON::ParserError => e
        raise Error, "MCP server returned unreadable JSON: #{e.message}"
      end
    end
  end
end
