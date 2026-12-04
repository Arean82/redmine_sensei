# frozen_string_literal: true

module RedmineSensei
  # Decides whether a save is worth a model call. Kept out of the model patch so
  # the decision can be tested without saving an issue.
  module Dispatcher
    module_function

    WATCHED = (RedmineSensei::FIELDS + %w[subject description]).uniq.freeze

    def issue_saved(issue, event)
      return false unless RedmineSensei.enabled?
      return false if RedmineSensei.dispatch_suppressed?
      return false if issue.nil? || issue.project.nil?
      return false unless relevant_event?(issue, event)
      return false unless SenseiRule.enabled.for_event(event).for_project(issue.project).exists?

      RedmineSensei::AnalyzeIssueJob.perform_later(issue.id, event.to_s)
      true
    end

    # A create always qualifies; an update only when a governed field changed,
    # so adding a comment does not trigger an analysis.
    def relevant_event?(issue, event)
      case event.to_s
      when 'created' then true
      when 'updated'
        issue.saved_changes.keys.any? { |field| WATCHED.include?(field) }
      else false
      end
    end
  end
end
