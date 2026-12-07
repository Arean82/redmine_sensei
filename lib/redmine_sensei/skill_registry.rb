# frozen_string_literal: true

module RedmineSensei
  # Holds code-registered skills and merges in the enabled database skills on
  # read. Same lifecycle as the context providers: Redmine re-runs plugin
  # initializers on every development reload, so the registry must be able to
  # start again from empty rather than accumulate stale blocks.
  module SkillRegistry
    class Error < StandardError; end
    class DuplicateKey < Error; end
    class InvalidSkill < Error; end

    KINDS = %w[field_edit note report classification].freeze

    module_function

    def code_skills
      @code_skills ||= {}
    end

    def register(key, label:, description: nil, kind: 'field_edit', instruction: nil,
                 tools: [], examples: [], read_only: true, executor: nil)
      normalised = key.to_s.strip
      raise InvalidSkill, 'a skill needs a key' if normalised.empty?
      raise InvalidSkill, "skill key #{normalised.inspect} is already registered" if code_skills.key?(normalised)
      raise InvalidSkill, "skill kind #{kind.inspect} is not one of #{KINDS.inspect}" unless KINDS.include?(kind.to_s)

      # Fail here, not at analysis time: a named tool that does not exist is a
      # registration bug, and registration happens once, in front of the person
      # who can fix it.
      Tools.assert_known!(tools)

      code_skills[normalised] = Skill.new(
        :key => normalised, :label => label, :description => description, :kind => kind,
        :instruction => instruction, :tools => tools, :examples => examples,
        :read_only => read_only, :source => 'code', :executor => executor
      )
    end

    def reset!
      @code_skills = {}
      Tools.reset!
    end

    # Code skills first, then database skills; a database skill cannot shadow a
    # code skill with the same key, because the code one is validated and shipped.
    def all
      merged = code_skills.each_with_object({}) { |(key, skill), result| result[key] = skill }
      database_skills.each do |skill|
        merged[skill.key] = skill unless merged.key?(skill.key)
      end
      merged
    end

    def fetch(key)
      all[key.to_s] || raise(InvalidSkill, "no such skill: #{key.inspect}")
    end

    def exists?(key)
      all.key?(key.to_s)
    end

    def names
      all.keys.sort
    end

    def database_skills
      return [] unless defined?(::SenseiSkill) && ::SenseiSkill.table_exists?

      ::SenseiSkill.enabled.order(:key).map { |record| from_record(record) }
    rescue StandardError => e
      # A half-migrated installation must not break the admin page.
      Rails.logger.warn("redmine_sensei: database skills unavailable: #{e.class}: #{e.message}")
      []
    end

    def from_record(record)
      Skill.new(
        :key => record.key, :label => record.label, :description => record.description,
        :kind => record.kind, :instruction => record.instruction,
        :tools => record.tools, :examples => record.examples,
        :read_only => record.read_only, :source => 'database'
      )
    end

    def assert_known!(skill_key)
      fetch(skill_key)
    end
  end
end
