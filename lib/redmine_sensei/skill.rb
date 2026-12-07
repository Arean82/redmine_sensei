# frozen_string_literal: true

module RedmineSensei
  # One capability a rule may be bound to. A code skill and a database skill
  # produce the same object, so nothing downstream needs to know which it is.
  #
  # The object is immutable on purpose: registration hands back a frozen value,
  # so a caller cannot mutate a skill another plugin is already using.
  class Skill
    attr_reader :key, :label, :description, :kind, :instruction,
                :tools, :examples, :read_only, :source

    def initialize(key:, label:, description: nil, kind: 'field_edit',
                   instruction: nil, tools: [], examples: [], read_only: true,
                   source: 'code', executor: nil)
      @key = key.to_s
      @label = label.to_s
      @description = description.to_s
      @kind = kind.to_s
      @instruction = instruction.to_s
      @tools = Array(tools).map(&:to_s).freeze
      @examples = Array(examples).freeze
      @read_only = read_only ? true : false
      @source = source.to_s
      @executor = executor
      freeze
    end

    def executor
      @executor
    end

    def code?
      source == 'code'
    end

    def database?
      source == 'database'
    end

    def to_h
      { :key => key, :label => label, :description => description, :kind => kind,
        :instruction => instruction, :tools => tools, :examples => examples,
        :read_only => read_only, :source => source }
    end
  end
end
