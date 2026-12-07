# frozen_string_literal: true

module RedmineSensei
  # Runs every rule whose trigger is "scheduled" over issues that have not moved
  # in that rule's stale_days, at most once per cooldown_days per issue.
  #
  # One job for the whole sweep, not one per issue: the batch limit keeps a
  # single run bounded, and the cooldown keeps the same issue from being
  # analysed every day. Queue it from cron with `redmine_sensei:triage`, or from
  # the button on the rules page.
  class ScheduledSweepJob < ActiveJob::Base
    queue_as :default

    # limit: lets the caller cap one run lower than the plugin setting, which is
    # what the LIMIT environment variable of the rake task does.
    def perform(limit: nil)
      return 0 unless RedmineSensei.enabled?

      limit = limit.to_i.positive? ? limit.to_i : RedmineSensei.scheduled_batch_limit
      analysed = 0

      SenseiRule.enabled.where(:trigger_event => 'issue_scheduled').find_each do |rule|
        break if analysed >= limit

        candidates_for(rule).each do |issue|
          break if analysed >= limit

          Analyzer.new(:rule => rule, :issue => issue).call
          analysed += 1
        end
      end

      Rails.logger.info("redmine_sensei: scheduled sweep analysed #{analysed} issue(s)")
      analysed
    rescue StandardError => e
      Rails.logger.error("redmine_sensei: scheduled sweep failed: #{e.class}: #{e.message}")
      raise
    end

    private

    # Visibility is evaluated for the rule's author, the same identity the prompt
    # uses, so a sweep can never look at an issue its owner could not see.
    def candidates_for(rule)
      identity = rule.author || User.anonymous
      cutoff = rule.stale_days.to_i.days.ago
      cooldown = rule.cooldown_days.to_i.days.ago

      scope = Issue.visible(identity).open.where('issues.updated_on <= ?', cutoff)
      scope = scope.where(:project_id => rule.project_id) if rule.project_id
      scope = scope.where(:project_id => project_ids_with_module(identity)) if rule.project_id.nil?

      recently_proposed = SenseiProposal.where(:rule_id => rule.id)
                                        .where('created_at >= ?', cooldown)
                                        .select(:issue_id)
      scope.where.not(:id => recently_proposed).order(:updated_on => :asc)
    end

    # A global rule still only applies where the Sensei module is enabled.
    def project_ids_with_module(_identity)
      Project.active.joins(:enabled_modules)
             .where(:enabled_modules => { :name => 'sensei' })
             .select(:id)
    end
  end
end
