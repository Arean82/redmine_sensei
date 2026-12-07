# frozen_string_literal: true

namespace :redmine_sensei do
  desc 'Run enabled Sensei rules on open/stale issues (env: STALE_DAYS=7, LIMIT=50)'
  task :triage => :environment do
    next unless RedmineSensei.enabled?

    stale_days = (ENV['STALE_DAYS'] || 7).to_i
    limit = (ENV['LIMIT'] || 50).to_i
    cutoff = stale_days.days.ago

    issues = Issue.open.where('issues.updated_on <= ?', cutoff).order(:updated_on => :asc).limit(limit)
    issues.find_each do |issue|
      RedmineSensei::AnalyzeIssueJob.perform_later(issue.id, 'scheduled')
    end
  end
end
