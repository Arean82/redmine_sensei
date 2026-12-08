# frozen_string_literal: true

module RedmineSensei
  # Builds a JSON Schema for one rule's answer so the provider enforces the
  # shape before the plugin ever sees it: known keys only, integers where an id
  # is expected, and enums for the ids that exist right now.
  #
  # This is an optimisation, not a guarantee. Providers that do not implement
  # structured outputs reject the request and the client falls back to the plain
  # json_object mode; Policy still validates every value either way.
  module ResponseSchema
    # A schema with thousands of enum values costs more than it saves; above this
    # the field is typed but not enumerated.
    MAX_ENUM = 200

    module_function

    def for(rule, issue)
      {
        'type' => 'object',
        'additionalProperties' => false,
        'required' => %w[changes rationale],
        'properties' => {
          'changes' => {
            'type' => 'object',
            'additionalProperties' => false,
            'required' => [],
            'properties' => field_properties(rule, issue)
          },
          'rationale' => { 'type' => 'string' },
          'confidence' => {
            'type' => 'object',
            'additionalProperties' => false,
            'properties' => confidence_properties(rule)
          }
        }
      }
    end

    def field_properties(rule, issue)
      rule.allowed_fields.each_with_object({}) do |field, properties|
        properties[field] = field_schema(field, issue)
      end
    end

    def confidence_properties(rule)
      rule.allowed_fields.each_with_object({}) do |field, properties|
        properties[field] = { 'type' => 'number', 'minimum' => 0, 'maximum' => 1 }
      end
    end

    # enums are only emitted when the list is short enough to be useful; a very
    # large project would otherwise send thousands of assignee ids in the schema.
    def field_schema(field, issue)
      return project_field_schema(field) if RedmineSensei.project_custom_field_field?(field)
      return custom_field_schema(field) if RedmineSensei.custom_field_field?(field)

      case field
      when 'subject', 'description' then { 'type' => 'string' }
      when 'priority_id' then id_schema(IssuePriority.active.sorted.pluck(:id))
      when 'tracker_id' then id_schema(issue.project ? issue.project.trackers.pluck(:id) : [])
      when 'status_id' then id_schema(IssueStatus.all.pluck(:id))
      when 'assigned_to_id' then id_schema(assignee_ids(issue))
      when 'category_id' then id_schema(issue.project ? issue.project.issue_categories.pluck(:id) : [])
      else { 'type' => 'string' }
      end
    end

    # Project custom fields are enumerated the same way, when the list is short
    # enough to be worth sending.
    def project_field_schema(field)
      return { 'type' => 'string' } if RedmineSensei::PROJECT_FIELDS.include?(field)

      custom_field = RedmineSensei.project_custom_field_for(field)
      return { 'type' => 'string' } if custom_field.nil?

      values = custom_field.possible_values.to_a
      return { 'type' => 'string' } if values.empty?

      { 'type' => 'string', 'enum' => values.map(&:to_s) }
    end

    def custom_field_schema(field)
      custom_field = RedmineSensei.custom_field_for(field)
      return { 'type' => 'string' } if custom_field.nil?

      values = custom_field.possible_values.to_a
      return { 'type' => 'string' } if values.empty?

      { 'type' => 'string', 'enum' => values.map(&:to_s) }
    end

    def id_schema(ids)
      schema = { 'type' => 'integer' }
      schema['enum'] = ids if ids.any? && ids.length <= MAX_ENUM
      schema
    end

    def assignee_ids(issue)
      return [] unless issue.project

      issue.project.assignable_users(issue.tracker).map(&:id)
    end
  end
end
