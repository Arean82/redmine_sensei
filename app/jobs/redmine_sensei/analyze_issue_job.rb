# frozen_string_literal: true

module RedmineSensei
  # Runs every rule that matches one issue event. One job per issue event, not
  # per rule, so a project with ten rules still enqueues one job.
  class AnalyzeIssueJob < ActiveJob::Base
    queue_as :default

    def perform(issue_id, event)
      issue = Issue.find_by(:id => issue_id)
      return if issue.nil? || issue.project.nil?

      SenseiRule.enabled.for_event(event).for_project(issue.project).find_each do |rule|
        next unless rule.applies_to?(issue, event)

        Analyzer.new(:rule => rule, :issue => issue).call
      end
    rescue StandardError => e
      Rails.logger.error("redmine_sensei: analysis of issue ##{issue_id} failed: #{e.class}: #{e.message}")
      raise
    end
  end
end
