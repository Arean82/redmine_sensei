# frozen_string_literal: true

module RedmineSensei
  # Stops analysis when a rule or the whole plugin has spent its daily
  # allowance. Counted from SenseiRun, so it reflects real attempts rather than
  # an estimate, and it survives a restart because the rows are in the database.
  #
  # A skipped run does not count: no provider call was made. Running, succeeded
  # and failed runs do, because each of them either is or was a request.
  class Budget
    Outcome = Struct.new(:allowed, :reason) do
      def allowed?
        allowed
      end
    end

    COUNTED_STATUSES = %w[running succeeded failed].freeze

    def self.check(rule, project: nil, now: Time.current)
      new(rule, :project => project, :now => now).check
    end

    def initialize(rule, project: nil, now: Time.current)
      @rule = rule
      @project = project
      @now = now
    end

    # Three ceilings, checked narrowest-first so the message names the limit that
    # actually stopped the run: the project's own budget, then the rule's, then the
    # plugin's. The rule and plugin share one calculation because a rule limit of 0
    # defers to the plugin one.
    def check
      project_outcome = check_project
      return project_outcome unless project_outcome.allowed?

      return Outcome.new(true, nil) if rule.nil?

      call_limit, token_limit = limits
      calls, tokens = usage

      if call_limit.positive? && calls >= call_limit
        return Outcome.new(false, "daily call limit reached (#{calls}/#{call_limit})")
      end
      if token_limit.positive? && tokens >= token_limit
        return Outcome.new(false, "daily token limit reached (#{tokens}/#{token_limit})")
      end

      Outcome.new(true, nil)
    end

    private

    attr_reader :rule, :project, :now

    def check_project
      budget = SenseiProjectBudget.for(project)
      return Outcome.new(true, nil) if budget.nil? || !budget.active?

      calls = project_scope.count
      tokens = project_scope.sum('COALESCE(prompt_tokens, 0) + COALESCE(completion_tokens, 0)').to_i

      call_limit = budget.daily_call_limit.to_i
      token_limit = budget.daily_token_limit.to_i

      if call_limit.positive? && calls >= call_limit
        return Outcome.new(false, "project daily call limit reached (#{calls}/#{call_limit})")
      end
      if token_limit.positive? && tokens >= token_limit
        return Outcome.new(false, "project daily token limit reached (#{tokens}/#{token_limit})")
      end

      Outcome.new(true, nil)
    end

    def project_scope
      SenseiRun.where(:created_at => window)
               .where(:status => COUNTED_STATUSES)
               .where(:project_id => project.is_a?(Integer) ? project : project.id)
    end

    # A rule limit of its own wins; 0 falls back to the plugin-wide setting.
    def limits
      [
        rule.daily_call_limit.to_i.positive? ? rule.daily_call_limit.to_i : RedmineSensei.daily_call_limit,
        rule.daily_token_limit.to_i.positive? ? rule.daily_token_limit.to_i : RedmineSensei.daily_token_limit
      ]
    end

    # Counted for the rule when the rule has a limit, otherwise for the whole
    # plugin, so one noisy rule cannot exhaust another's allowance silently.
    def usage
      scope = SenseiRun.where(:created_at => window).where(:status => COUNTED_STATUSES)
      scope = scope.where(:rule_id => rule.id) if rule.daily_call_limit.to_i.positive? ||
                                                 rule.daily_token_limit.to_i.positive?

      [scope.count, scope.sum('COALESCE(prompt_tokens, 0) + COALESCE(completion_tokens, 0)').to_i]
    end

    def window
      now.beginning_of_day..now.end_of_day
    end
  end
end
