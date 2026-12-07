# frozen_string_literal: true

module RedmineSensei
  # The set of tools a skill or a rule may name, and the only place a tool is
  # executed.
  #
  # Every tool here is read-only by contract: a tool returns data, it never
  # writes. Writes stay in Applier, behind a human approval. That is why
  # `read_only: false` exists in the definition but no tool uses it — the loop
  # refuses to run a tool that declares otherwise.
  module Tools
    Definition = Struct.new(:name, :description, :parameters, :read_only, :handler, keyword_init: true)

    class UnknownTool < StandardError; end
    class ToolError < StandardError; end
    class WriteToolRefused < StandardError; end

    TIMEOUT_DEFAULT = 5

    module_function

    def registry
      @registry ||= {}
    end

    def register(name, description:, parameters: {}, handler:, read_only: true)
      key = name.to_s
      raise ArgumentError, 'a tool needs a name' if key.empty?
      raise ArgumentError, 'a tool needs a handler' if handler.nil?

      registry[key] = Definition.new(:name => key, :description => description.to_s,
                                     :parameters => parameters, :read_only => read_only,
                                     :handler => handler)
    end

    # Not named defined?: `defined?` is a Ruby keyword and would always answer
    # truthily, which silently disabled the unknown-tool check.
    def known?(name)
      registry.key?(name.to_s)
    end

    def names
      registry.keys.sort
    end

    def fetch(name)
      registry.fetch(name.to_s) do
        raise UnknownTool, "unknown tool #{name.inspect}; known tools: #{names.inspect}"
      end
    end

    def assert_known!(names_used)
      unknown = Array(names_used).map(&:to_s).reject { |name| known?(name) }
      return if unknown.empty?

      raise UnknownTool, "unknown tool(s) #{unknown.inspect}; known tools: #{names.inspect}"
    end

    # Runs one tool and returns its result as a string the model can read.
    # Read-only is enforced here, not only at registration, so a tool that was
    # registered before the rule existed still cannot write.
    def execute(name, context:, arguments: {}, timeout: nil)
      definition = fetch(name)
      raise WriteToolRefused, "tool #{name} is not read-only" unless definition.read_only

      limit = (timeout || RedmineSensei.tool_timeout).to_i
      result = nil
      error = nil

      thread = Thread.new do
        begin
          result = definition.handler.call(context, arguments || {})
        rescue StandardError => e
          error = e
        end
      end

      unless thread.join(limit.positive? ? limit : TIMEOUT_DEFAULT)
        thread.kill
        raise ToolError, "tool #{name} timed out after #{limit}s"
      end

      raise ToolError, "#{error.class}: #{error.message}" if error

      result.is_a?(String) ? result : result.to_json
    end

    # Definitions in the shape an OpenAI-compatible provider expects.
    def definitions(names_used)
      Array(names_used).map do |name|
        definition = fetch(name)
        {
          'type' => 'function',
          'function' => {
            'name' => definition.name,
            'description' => definition.description,
            'parameters' => definition.parameters
          }
        }
      end
    end

    # Called from the same reload path as the context providers: a block captured
    # before a development reload may point at constants that were replaced.
    def reset!
      @registry = {}
    end
  end
end
