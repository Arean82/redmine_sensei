# frozen_string_literal: true

namespace :redmine_sensei do
  # The scheduler entry point. Each rule owns its own windows (stale_days,
  # cooldown_days) and its own budget, so there is nothing to pass here; LIMIT is
  # the plugin-wide safety cap, measured in analyses per sweep.
  desc 'Queue the scheduled sweep (cron entry point; LIMIT caps analyses per run)'
  task :triage => :environment do
    unless RedmineSensei.enabled?
      puts 'redmine_sensei: disabled in the plugin settings, nothing to do'
      next
    end

    limit = ENV['LIMIT'].to_s.strip.to_i
    limit = RedmineSensei.scheduled_batch_limit unless limit.positive?
    RedmineSensei::ScheduledSweepJob.perform_later(:limit => limit)

    puts "redmine_sensei: queued the scheduled sweep (cap #{limit} analyses)"
  end
end
