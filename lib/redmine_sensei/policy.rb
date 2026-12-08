# frozen_string_literal: true

module RedmineSensei
  # Validates a model's proposed changes against Redmine's own data before
  # anything is stored as a proposal.
  #
  # Everything here is deterministic and independent of the model: a field that
  # is not whitelisted on the rule is dropped, a value that does not resolve to
  # an active record is rejected with a reason, and a value identical to the
  # current one is dropped as a no-op. Nothing raises on bad input; the caller
  # gets accepted, rejected and errors back.
  class Policy
    Result = Struct.new(:accepted, :rejected, :errors, keyword_init: true) do
      def accepted?
        errors.empty? && accepted.any?
      end

      def rejected?
        rejected.any? || errors.any?
      end
    end

    attr_reader :issue, :rule

    # The constructor still takes the issue under analysis. Which object the
    # proposal writes to comes from the rule, so the two can never disagree.
    def initialize(issue, rule)
      @issue = issue
      @rule = rule
    end

    # The write target: the project for a project rule, the issue otherwise.
    def target
      @target ||= project_target? ? issue.project : issue
    end

    def project_target?
      rule.respond_to?(:project_target?) && rule.project_target?
    end

    # Base fields plus the custom fields that actually exist. A stored id whose
    # custom field was deleted after the rule was written is dropped here rather
    # than failing later on every write.
    def allowed_fields
      if project_target?
        rule.allowed_fields.select { |field| RedmineSensei.valid_project_field?(field) }
      else
        rule.allowed_fields.select { |field| RedmineSensei.valid_field?(field) }
      end
    end

    # changes: Hash of field name => value, as produced by the model.
    def filter(changes)
      accepted = {}
      rejected = {}
      errors = []

      unless changes.is_a?(Hash)
        return Result.new(accepted: accepted, rejected: rejected,
                          errors: [{ :field => 'changes', :message => 'not a JSON object' }])
      end

      changes.each do |raw_field, raw_value|
        field = raw_field.to_s
        unless allowed_fields.include?(field)
          rejected[field] = { :value => raw_value, :message => 'field not allowed by this rule' }
          next
        end

        value, problem = normalise(field, raw_value)
        if problem
          errors << { :field => field, :message => problem }
        elsif same_value?(field, value, current_value(field))
          next
        else
          accepted[field] = value
        end
      end

      Result.new(accepted: accepted, rejected: rejected, errors: errors)
    end

    def current_value(field)
      if project_target?
        id = RedmineSensei.project_custom_field_id(field)
        return target.read_attribute(field) if id.nil?

        return target.custom_field_value(id)
      end

      id = RedmineSensei.custom_field_id(field)
      return issue.read_attribute(field) if id.nil?

      issue.custom_field_value(id)
    end

    # The values to compare against later to detect that an issue changed
    # between proposal and approval.
    def baseline(fields = allowed_fields)
      fields.each_with_object({}) { |field, memo| memo[field] = current_value(field) }
    end

    private

    def same_value?(field, left, right)
      if id_field?(field)
        left.to_i == right.to_i && !(left.nil? ^ right.nil?)
      else
        RedmineSensei.comparable_value(left) == RedmineSensei.comparable_value(right)
      end
    end

    def id_field?(field)
      field.end_with?('_id')
    end

    def normalise(field, value)
      return normalise_project_field(field, value) if project_target?
      return normalise_custom_field(field, value) if RedmineSensei.custom_field_field?(field)

      case field
      when 'subject' then normalise_subject(value)
      when 'description' then [value.to_s, nil]
      when 'priority_id' then normalise_priority(value)
      when 'assigned_to_id' then normalise_assignee(value)
      when 'tracker_id' then normalise_tracker(value)
      when 'status_id' then normalise_status(value)
      when 'category_id' then normalise_category(value)
      else [nil, 'unsupported field']
      end
    end

    def normalise_subject(value)
      text = value.to_s.strip
      return [nil, 'subject cannot be empty'] if text.empty?

      limit = subject_max_length
      return [nil, "subject is longer than #{limit} characters"] if text.length > limit

      [text, nil]
    end

    # nil and '' both mean "no assignee": an unassign is a legitimate change.
    def normalise_assignee(value)
      return [nil, nil] if value.nil? || value.to_s.strip.empty?

      id = to_id(value)
      return [nil, 'assigned_to_id must be an integer'] if id.nil?

      allowed = issue.project ? issue.project.assignable_users(issue.tracker).map(&:id) : []
      return [nil, "user #{id} cannot be assigned to this issue"] unless allowed.include?(id)

      [id, nil]
    end

    # nil and '' both mean "no category", mirroring the assignee rule.
    def normalise_category(value)
      return [nil, nil] if value.nil? || value.to_s.strip.empty?

      id = to_id(value)
      return [nil, 'category_id must be an integer'] if id.nil?

      project = issue.project
      exists = project.present? && project.issue_categories.exists?(:id => id)
      return [nil, "category #{id} does not belong to this project"] unless exists

      [id, nil]
    end

    def normalise_priority(value)
      id = to_id(value)
      return [nil, 'priority_id must be an integer'] if id.nil?

      priority = IssuePriority.active.find_by(:id => id)
      return [nil, "priority #{id} does not exist"] if priority.nil?

      [priority.id, nil]
    end

    def normalise_tracker(value)
      id = to_id(value)
      return [nil, 'tracker_id must be an integer'] if id.nil?
      return [nil, "tracker #{id} is not enabled for this project"] unless issue.project

      tracker = issue.project.trackers.find_by(:id => id)
      return [nil, "tracker #{id} is not enabled for this project"] if tracker.nil?

      [tracker.id, nil]
    end

    # A custom field value is normalised and validated with the field's own
    # format, so a list field only accepts its possible values and a date field
    # only accepts a date. The same validator Redmine runs on save is used, which
    # keeps this class and the database in agreement.
    # name and description are the two project columns a rule may propose; the
    # custom fields go through the field's own format validator, exactly as issue
    # custom fields do.
    def normalise_project_field(field, value)
      return [value.to_s, nil] if field == 'description'

      if field == 'name'
        text = value.to_s.strip
        return [nil, 'name cannot be empty'] if text.empty?

        limit = project_name_limit
        return [nil, "name is longer than #{limit} characters"] if text.length > limit

        return [text, nil]
      end

      normalise_project_custom_field(field, value)
    end

    def normalise_project_custom_field(field, value)
      custom_field = RedmineSensei.project_custom_field_for(field)
      return [nil, 'custom field does not exist'] if custom_field.nil?

      available = target.custom_field_values.map(&:custom_field_id)
      unless available.include?(custom_field.id)
        return [nil, 'custom field is not available on this project']
      end

      normalised = cast_project_custom_value(custom_field, value)
      candidate = CustomFieldValue.new(:custom_field => custom_field,
                                       :customized => target, :value => normalised)
      errors = custom_field.format.validate_custom_value(candidate)
      return [nil, errors.first] if errors.any?

      [normalised, nil]
    end

    def cast_project_custom_value(custom_field, value)
      cast_custom_value(custom_field, value)
    end

    # Read from Project's own length validator rather than repeating 255 here, so
    # a Redmine that changes the limit is followed instead of contradicted.
    def project_name_limit
      validator = Project.validators_on(:name).detect do |candidate|
        candidate.respond_to?(:options) && candidate.options[:maximum].present?
      end
      validator ? validator.options[:maximum] : 255
    end

    def normalise_custom_field(field, value)
      custom_field = RedmineSensei.custom_field_for(field)
      return [nil, 'custom field does not exist'] if custom_field.nil?

      visible = issue.custom_field_values.map(&:custom_field_id)
      unless visible.include?(custom_field.id)
        return [nil, 'custom field is not available on this issue']
      end

      normalised = cast_custom_value(custom_field, value)
      candidate = CustomFieldValue.new(:custom_field => custom_field,
                                       :customized => issue,
                                       :value => normalised)
      errors = custom_field.format.validate_custom_value(candidate)
      return [nil, errors.first] if errors.any?

      [normalised, nil]
    end

    # Checkboxes and multi-selects arrive as arrays; a single value is wrapped so
    # the format validator sees the same shape the form would send.
    def cast_custom_value(custom_field, value)
      case custom_field.field_format
      when 'bool'
        value.to_s.in?(%w[1 true yes on]) ? '1' : '0'
      when 'int'
        text = value.to_s.strip
        text.empty? ? '' : Integer(text, 10).to_s
      when 'float'
        text = value.to_s.strip
        text.empty? ? '' : Float(text).to_s
      when 'date', 'list', 'enumeration', 'string', 'text'
        custom_field.multiple? ? Array(value).map(&:to_s) : value.to_s.strip
      else
        value.to_s
      end
    rescue ArgumentError, TypeError
      value.to_s
    end

    def normalise_status(value)
      id = to_id(value)
      return [nil, 'status_id must be an integer'] if id.nil?

      status = IssueStatus.find_by(:id => id)
      return [nil, "status #{id} does not exist"] if status.nil?

      [status.id, nil]
    end

    def to_id(value)
      Integer(value.to_s.strip)
    rescue ArgumentError, TypeError
      nil
    end

    # Read from the model's own validator instead of repeating 255 in the code.
    def subject_max_length
      validator = Issue.validators_on(:subject).detect do |candidate|
        candidate.is_a?(ActiveModel::Validations::LengthValidator)
      end
      validator&.options&.fetch(:maximum, nil) || 255
    end
  end
end
