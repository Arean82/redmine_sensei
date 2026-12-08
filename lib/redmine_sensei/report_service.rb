# frozen_string_literal: true

module RedmineSensei
  # Project health for a window of days: open, overdue and stale issues, hours
  # logged, and comment activity. The numbers are plain SQL over the project's own
  # records; only the summary sentence can come from a model.
  #
  # It is metered like every other assistant surface: the per-user daily limit is
  # checked before the call and the call is recorded afterwards, so a report does
  # not quietly spend an operator's budget.
  class ReportService
    STALE_AFTER_DAYS = 14
    DEFAULT_DAYS = 7
    MAX_DAYS = 90

    def initialize(project, days: DEFAULT_DAYS, user: nil)
      @project = project
      @days = days.to_i.clamp(1, MAX_DAYS)
      @user = user || User.current
    end

    def generate
      metrics = measure
      { :metrics => metrics, :summary => summarise(metrics) }
    end

    # Read-only aggregates, all scoped to the project. `open` is Redmine's own
    # scope, so a closed status is whatever the installation says it is.
    def measure
      since = @days.days.ago.to_date
      open_scope = @project.issues.open
      {
        :days => @days,
        :open_issues => open_scope.count,
        :overdue_issues => open_scope.where('due_date < ?', Date.current).count,
        :stale_issues => open_scope.where('updated_on < ?', STALE_AFTER_DAYS.days.ago).count,
        :hours_logged => TimeEntry.where(:project_id => @project.id)
                                  .where('spent_on >= ?', since).sum(:hours).to_f.round(2),
        :comments_count => Journal.joins(:issue)
                                  .where(:issues => { :project_id => @project.id })
                                  .where('journals.created_on >= ?', @days.days.ago)
                                  .where.not(:notes => [nil, ''])
                                  .count
      }
    end

    private

    def summarise(metrics)
      client = LlmClient.new
      return fallback_summary(metrics) unless client.configured?
      return fallback_summary(metrics) if SenseiUsage.over_quota?(@user)

      response = client.chat(messages(metrics))
      SenseiUsage.record(@user, :prompt_tokens => response&.prompt_tokens,
                                 :completion_tokens => response&.completion_tokens)

      response&.content.to_s.strip.presence || fallback_summary(metrics)
    rescue StandardError => e
      Rails.logger.warn("redmine_sensei: report summary failed: #{e.class}: #{e.message}")
      fallback_summary(metrics)
    end

    def messages(metrics)
      [
        { :role => 'system',
          :content => <<~TEXT },
            You summarise project health for a Redmine project.
            Answer with 3 or 4 short bullets, no headings, no preamble.
            Use only the numbers given; never invent a figure.
          TEXT
        { :role => 'user', :content => prompt(metrics) }
      ]
    end

    def prompt(metrics)
      <<~TEXT
        Project: #{@project.name}
        Window: last #{metrics[:days]} days
        Open issues: #{metrics[:open_issues]}
        Overdue issues: #{metrics[:overdue_issues]}
        Stale issues (no change in #{STALE_AFTER_DAYS} days): #{metrics[:stale_issues]}
        Hours logged: #{metrics[:hours_logged]}
        Issue comments: #{metrics[:comments_count]}
      TEXT
    end

    # Without a provider the page still has to say something true.
    def fallback_summary(metrics)
      I18n.t('sensei.report.fallback',
             :open => metrics[:open_issues],
             :overdue => metrics[:overdue_issues],
             :stale => metrics[:stale_issues],
             :hours => metrics[:hours_logged],
             :comments => metrics[:comments_count],
             :days => metrics[:days])
    end
  end
end
