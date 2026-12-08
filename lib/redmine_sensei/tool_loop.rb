# frozen_string_literal: true

module RedmineSensei
  # Drives a conversation that may call read-only tools.
  #
  # The loop is bounded three ways, because an unbounded tool loop is the fastest
  # way to turn a cheap rule into an expensive one: a maximum number of tool
  # calls per analysis, a timeout on each tool, and every provider turn counts
  # toward the same daily budget as a normal call.
  class ToolLoop
    Invocation = Struct.new(:name, :arguments, :duration_ms, :result_bytes, :error, keyword_init: true)

    Result = Struct.new(:content, :invocations, :turns, keyword_init: true)

    def initialize(client, messages, tool_names:, context:, max_calls: nil)
      @client = client
      @messages = messages.map(&:dup)
      @tool_names = Array(tool_names).map(&:to_s)
      @context = context
      prepend_tool_instructions!
      @max_calls = (max_calls || RedmineSensei.max_tool_calls).to_i
      @invocations = []
      @turns = 0
    end

    def call
      loop do
        @turns += 1
        response = @client.chat(@messages, :tools => definitions)

        calls = Array(response.tool_calls)
        return finish(response.content) if calls.empty?
        return finish(response.content) if budget_spent?

        calls.each { |call| handle(call) }
        return finish(nil) if @invocations.length >= @max_calls && @max_calls.positive?
      end
    end

    private

    # A remote server can describe how its own tools should be used; that text is
    # prepended once, and only when one of its tools is actually offered.
    def prepend_tool_instructions!
      instructions = McpClient.applicable_instructions(@tool_names)
      return if instructions.empty?

      @messages.unshift(:role => 'system', :content => instructions)
    end

    def definitions
      @definitions ||= begin
        # Remote MCP tools are discovered on first use, never at boot: a server
        # that is down must not stop Redmine from starting.
        McpClient.register_tools! if McpClient.enabled?
        @tool_names.empty? ? nil : Tools.definitions(@tool_names)
      end
    end

    def budget_spent?
      @max_calls.positive? && @invocations.length >= @max_calls
    end

    def handle(call)
      name = call_name(call)
      arguments = call_arguments(call)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      begin
        output = Tools.execute(name, :context => @context, :arguments => arguments)
        record(name, arguments, started, output, nil)
        @messages << { :role => 'tool', :tool_call_id => call_id(call),
                       :name => name, :content => output }
      rescue Tools::ToolError, Tools::UnknownTool, Tools::WriteToolRefused => e
        record(name, arguments, started, nil, e)
        @messages << { :role => 'tool', :tool_call_id => call_id(call),
                       :name => name, :content => "error: #{e.message}" }
      end
    end

    def record(name, arguments, started, output, error)
      @invocations << Invocation.new(
        :name => name,
        :arguments => arguments,
        :duration_ms => ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round,
        # The size only: storing the result body would turn the diagnostics table
        # into a copy of the project.
        :result_bytes => output.to_s.bytesize,
        :error => error&.class&.name
      )
    end

    def finish(content)
      Result.new(:content => content.to_s, :invocations => @invocations, :turns => @turns)
    end

    def call_name(call)
      function = call['function'] || call[:function] || {}
      (function['name'] || function[:name]).to_s
    end

    def call_arguments(call)
      function = call['function'] || call[:function] || {}
      raw = function['arguments'] || function[:arguments]
      return raw if raw.is_a?(Hash)
      return {} if raw.to_s.strip.empty?

      parsed = JSON.parse(raw.to_s)
      parsed.is_a?(Hash) ? parsed : {}
    rescue JSON::ParserError
      {}
    end

    def call_id(call)
      call['id'] || call[:id] || call['tool_call_id'] || call[:tool_call_id]
    end
  end
end
