# frozen_string_literal: true

require 'open3'
require 'json'

module RedmineSensei
  # Client side of MCP. Each configured server (SenseiMcpServer) is discovered
  # over its own transport — streamable HTTP or a spawned stdio process — and its
  # tools are exposed to Sensei's read-only tool loop under a per-server prefix.
  #
  # Two rules keep this safe. Nothing is fetched at boot, so a provider that is
  # down cannot stop Redmine from starting, and every discovered tool is
  # registered read-only unless the server row says otherwise, because the loop
  # refuses anything else anyway.
  class McpClient
    MAX_TOOLS = 50
    DEFAULT_PREFIX = 'mcp__'
    DEFAULT_CACHE_MINUTES = 10
    DEFAULT_TIMEOUT = 5
    SETTINGS_SERVER_NAME = 'settings'

    class Error < StandardError; end

    # A server row, or the legacy single-server configuration from the settings
    # page, normalised to one shape so the rest of the client does not care.
    Config = Struct.new(:id, :name, :transport, :url, :command, :arguments, :token,
                        :prefix, :cache_minutes, :timeout, :read_only, :instructions,
                        keyword_init: true) do
      def http?
        transport.to_s != 'stdio'
      end

      def stdio?
        transport.to_s == 'stdio'
      end
    end

    class << self
      def servers
        list = SenseiMcpServer.enabled.ordered.map { |row| from_row(row) }
        list += settings_configs
        return list if list.any?

        legacy = legacy_config
        legacy ? [legacy] : []
      end

      # Servers declared as JSON in the settings form, for installations that
      # cannot use the admin page. Rows and this list are additive: a project can
      # have both. Every entry is validated the same way a row is, and a bad entry
      # is logged and skipped rather than aborting the rest — a typo in the fifth
      # server must not hide the first four.
      def settings_configs
        return [] unless RedmineSensei.settings['mcp_client_enabled'].to_s == '1'

        raw = RedmineSensei.settings['mcp_client_servers'].to_s.strip
        return [] if raw.empty?

        parsed = begin
          JSON.parse(raw)
        rescue StandardError => e
          Rails.logger.warn("redmine_sensei: mcp_client_servers is not valid JSON: #{e.message}")
          return []
        end
        return [] unless parsed.is_a?(Array)

        parsed.each_with_index.filter_map { |entry, index| from_settings_hash(entry, index) }
      end

      def from_settings_hash(entry, index)
        return nil unless entry.is_a?(Hash)
        return nil if entry['enabled'] == false || entry['enabled'].to_s.strip == '0'

        transport = entry['transport'].to_s.strip
        transport = 'http' if transport.empty?
        url = entry['url'].to_s.strip
        command = entry['command'].to_s.strip
        return nil if transport == 'http' && url.empty?
        return nil if transport == 'stdio' && command.empty?

        name = entry['name'].to_s.strip
        name = "settings_#{index + 1}" if name.empty?

        Config.new(:id => nil, :name => name, :transport => transport,
                   :url => (url.empty? ? nil : url), :command => (command.empty? ? nil : command),
                   :arguments => normalize_arguments(entry['arguments']),
                   :token => RedmineSensei.decrypt_api_key(entry['token'].to_s.strip),
                   :prefix => prefix_or_default(entry['prefix']),
                   :cache_minutes => setting_cache_minutes,
                   :timeout => setting_timeout,
                   :read_only => setting_read_only,
                   :instructions => entry['instructions'].to_s.strip.presence)
      rescue StandardError => e
        Rails.logger.warn("redmine_sensei: skipping mcp_client_servers entry #{index + 1}: #{e.class}: #{e.message}")
        nil
      end

      def normalize_arguments(value)
        case value
        when Array then value.map(&:to_s)
        when String then value.split(' ').map(&:strip).reject(&:empty?)
        else []
        end
      end

      def prefix_or_default(value)
        text = value.to_s.strip
        text.empty? ? DEFAULT_PREFIX : text
      end

      def from_row(row)
        Config.new(:id => row.id, :name => row.name, :transport => row.transport,
                   :url => row.url, :command => row.command, :arguments => row.arguments,
                   :token => row.token_plain, :prefix => row.prefix, :cache_minutes => row.cache_minutes,
                   :timeout => row.timeout, :read_only => row.read_only,
                   :instructions => row.instructions)
      end

      # Backwards compatibility: an installation that configured the single server
      # in the settings form keeps working after the table was introduced.
      def legacy_config
        return nil unless RedmineSensei.settings['mcp_client_enabled'].to_s == '1'

        url = ENV['REDMINE_SENSEI_MCP_URL'].to_s.strip
        url = RedmineSensei.settings['mcp_client_url'].to_s.strip if url.empty?
        return nil if url.empty?

        token = ENV['REDMINE_SENSEI_MCP_TOKEN'].to_s.strip
        token = RedmineSensei.decrypt_api_key(RedmineSensei.settings['mcp_client_token'].to_s.strip) if token.empty?

        Config.new(:id => nil, :name => SETTINGS_SERVER_NAME, :transport => 'http', :url => url,
                   :command => nil, :arguments => [], :token => token,
                   :prefix => setting_prefix, :cache_minutes => setting_cache_minutes,
                   :timeout => setting_timeout, :read_only => setting_read_only,
                   :instructions => nil)
      end

      def setting_prefix
        value = RedmineSensei.settings['mcp_client_prefix'].to_s.strip
        value.empty? ? DEFAULT_PREFIX : value
      end

      def setting_cache_minutes
        value = RedmineSensei.settings['mcp_client_cache_minutes'].to_i
        value.positive? ? value : DEFAULT_CACHE_MINUTES
      end

      def setting_timeout
        value = RedmineSensei.settings['mcp_client_timeout'].to_i
        value.positive? ? value : DEFAULT_TIMEOUT
      end

      def setting_read_only
        RedmineSensei.settings['mcp_client_read_only'].to_s != '0'
      end

      def enabled?
        servers.any?
      end

      def cache_key(config)
        "redmine_sensei/mcp_client/tools/#{config.id || config.name}"
      end

      def tools(config, refresh: false)
        Rails.cache.delete(cache_key(config)) if refresh
        cached = Rails.cache.read(cache_key(config))
        return cached if cached.is_a?(Array)

        fetched = fetch_tools(config)
        Rails.cache.write(cache_key(config), fetched,
                          :expires_in => (config.cache_minutes || DEFAULT_CACHE_MINUTES).minutes)
        fetched
      end

      def reset!(config = nil)
        if config
          Rails.cache.delete(cache_key(config))
        else
          servers.each { |server| Rails.cache.delete(cache_key(server)) }
        end
      end

      def qualified_name(config, tool_name)
        "#{config.prefix}#{tool_name}"
      end

      def remote_name(config, qualified)
        marker = config.prefix.to_s
        text = qualified.to_s
        text.start_with?(marker) ? text[marker.length..].to_s : nil
      end

      # Registers every discovered tool. Failures are logged and skipped, never
      # raised: a dead server must not break boot or a request.
      def register_tools!
        registered = 0
        servers.each do |config|
          begin
            tools(config).first(MAX_TOOLS).each do |tool|
              name = qualified_name(config, tool['name'])
              Tools.register(name, :description => tool['description'].to_s,
                                   :parameters => tool['inputSchema'] || {},
                                   :read_only => config.read_only != false,
                                   :handler => handler_for(config, tool['name']))
              registered += 1
            end
          rescue StandardError => e
            Rails.logger.warn("redmine_sensei: MCP server #{config.name} could not be used: #{e.class}: #{e.message}")
          end
        end
        registered
      end

      # Instructions from the servers whose tools appear in `names`, in server
      # order, each labelled so two servers cannot be confused.
      def applicable_instructions(names)
        used = Array(names).map(&:to_s)
        return '' if used.empty?

        parts = servers.filter_map do |config|
          next nil unless used.any? { |name| name.start_with?(config.prefix.to_s) }

          text = config.instructions.to_s.strip
          next nil if text.empty?

          "#{config.name}: #{text}"
        end
        parts.join("\n\n")
      end

      def handler_for(config, remote)
        lambda do |_context, arguments|
          call_tool(config, remote, arguments)
        end
      end

      def call_tool(config, name, arguments = {})
        result = request(config, 'tools/call', 'name' => name.to_s, 'arguments' => arguments || {})
        render_result(result['content'] || result)
      end

      def fetch_tools(config)
        result = request(config, 'tools/list', {})
        list = result['tools']
        list.is_a?(Array) ? list.select { |tool| tool.is_a?(Hash) && tool['name'].is_a?(String) } : []
      end

      def render_result(content)
        return content if content.is_a?(String)

        Array(content).map do |block|
          next block.to_s unless block.is_a?(Hash)

          block['text'] || block['data'] || block.to_json
        end.join("\n")
      end

      def request(config, method, params)
        payload = config.http? ? http_request(config, method, params) : stdio_request(config, method, params)
        raise Error, payload['error'].to_s if payload['error']

        payload['result'] || {}
      end

      def rpc_body(method, params)
        { :jsonrpc => '2.0', :id => 1, :method => method, :params => params }.to_json
      end

      # ---- streamable HTTP --------------------------------------------------
      def http_request(config, method, params)
        raise Error, 'no MCP server URL configured' if config.url.to_s.strip.empty?

        response = post(config, config.url, rpc_body(method, params), 1)
        raise Error, "MCP server answered #{response.code}" unless response.is_a?(Net::HTTPSuccess)

        parse_response(response.body)
      end

      def post(config, target, body, redirects_left)
        uri = URI.parse(target)
        request = Net::HTTP::Post.new(uri.request_uri)
        headers(config).each { |key, value| request[key] = value }
        request.body = body
        response = http_for(uri, config.timeout).request(request)

        if response.is_a?(Net::HTTPRedirection) && redirects_left.positive?
          location = response['location'].to_s
          return post(config, location, body, redirects_left - 1) if location.start_with?('http')
        end

        response
      end

      def headers(config)
        base = { 'Content-Type' => 'application/json',
                 'Accept' => 'application/json, text/event-stream' }
        token = config.token.to_s
        base['Authorization'] = "Bearer #{token}" unless token.empty?
        base
      end

      def http_for(uri, timeout)
        limit = timeout.to_i.positive? ? timeout.to_i : DEFAULT_TIMEOUT
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == 'https'
        http.open_timeout = limit
        http.read_timeout = limit
        http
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

      # ---- stdio ------------------------------------------------------------
      #
      # One request per spawn: MCP over stdio is line-delimited JSON-RPC, and a
      # short-lived process per call keeps a hung server from holding a pipe open
      # for the rest of the request.
      def stdio_request(config, method, params)
        command = config.command.to_s
        raise Error, 'no MCP command configured for the stdio server' if command.empty?

        argv = [command] + Array(config.arguments).map(&:to_s)
        output = nil
        errors = ''
        Open3.popen3(*argv) do |stdin, stdout, stderr, wait|
          stdin.puts(rpc_body(method, params))
          stdin.flush
          stdin.close
          output = read_line(stdout, config.timeout)
          errors = stderr.read.to_s
          wait.join
        end
        # An empty answer with something on stderr is a broken server, not an
        # empty result: say which, or the operator has nothing to act on.
        if output.to_s.strip.empty? && !errors.empty?
          raise Error, "MCP stdio server failed: #{errors.strip.split("\n").first}"
        end

        parse_response(output.to_s)
      rescue Errno::ENOENT => e
        raise Error, "MCP stdio command not found: #{e.message}"
      end

      def read_line(io, timeout)
        limit = timeout.to_i.positive? ? timeout.to_i : DEFAULT_TIMEOUT
        line = nil
        thread = Thread.new { line = io.gets }
        unless thread.join(limit)
          thread.kill
          raise Error, "MCP stdio server did not answer within #{limit}s"
        end

        line
      end
    end
  end
end
