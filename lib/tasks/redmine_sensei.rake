# frozen_string_literal: true

namespace :redmine_sensei do
  desc 'Delete Sensei runs and never-applied proposals older than the retention setting'
  task :prune => :environment do
    result = RedmineSensei::Pruner.new.call
    puts "redmine_sensei: pruned #{result.runs} runs, #{result.proposals} proposals, " \
         "#{result.audit_entries} audit entries"
  end

  desc 'List the models the configured provider reports'
  task :models => :environment do
    result = RedmineSensei::ModelCatalog.refresh
    abort "redmine_sensei: #{result.error}" unless result.ok?

    puts result.models
  end

  desc 'Print Sensei proposal and run counts'
  task :stats => :environment do
    puts "rules:      #{SenseiRule.count}"
    puts "proposals:  #{SenseiProposal.group(:status).count.inspect}"
    puts "runs:       #{SenseiRun.group(:status).count.inspect}"
    puts "retention:  #{RedmineSensei.retention_days} days"
    puts "rejections (30 days): #{SenseiProposal.rejection_reason_counts.inspect}"
  end
end
