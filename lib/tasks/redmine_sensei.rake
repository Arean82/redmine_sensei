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

  desc 'Report which locale keys a translation is missing (LOCALE=de, VERBOSE=1)'
  task :locales => :environment do
    report = RedmineSensei::LocaleReport.new
    locales = ENV['LOCALE'].present? ? [ENV['LOCALE']] : report.locales_with_files

    if locales.empty?
      puts 'redmine_sensei: only en.yml is present, nothing to compare'
      next
    end

    locales.each do |locale|
      missing = report.missing(locale)
      if missing.empty?
        puts "#{locale}: complete (#{report.keys.size} keys)"
      else
        puts "#{locale}: #{missing.size} of #{report.keys.size} keys missing"
        missing.each { |key| puts "  #{key}" } if ENV['VERBOSE'].present?
      end
    end
  end

  desc 'Print Sensei proposal and run counts'
  task :stats => :environment do
    puts "rules:      #{SenseiRule.count}"
    puts "proposals:  #{SenseiProposal.group(:status).count.inspect}"
    puts "runs:       #{SenseiRun.group(:status).count.inspect}"
    puts "retention:  #{RedmineSensei.retention_days} days"
    puts "rejections (30 days): #{SenseiProposal.rejection_reason_counts.inspect}"
  end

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

  desc 'Replay recorded model answers through the pipeline (CASES=path, default test/fixtures/evaluation/cases.yml)'
  task :evaluate => :environment do
    path = ENV['CASES'].to_s.strip
    path = Rails.root.join('plugins', 'redmine_sensei', 'test', 'fixtures',
                           'evaluation', 'cases.yml').to_s if path.empty?

    unless File.file?(path)
      warn "no such cases file: #{path}"
      exit 1
    end

    results = RedmineSensei::Evaluation.new(path).run
    results.each do |result|
      puts format('%-40s %s  %s', result.name, result.passed ? 'PASS' : 'FAIL', result.detail)
    end

    failures = results.count { |result| !result.passed }
    puts "#{results.length} cases, #{failures} failed"
    exit(failures.zero? ? 0 : 1)
  end

  desc 'Index a project for retrieval (PROJECT=identifier, default: every active project)'
  task :index => :environment do
    unless RedmineSensei::Retriever.new.available?
      warn 'set an embedding model in the plugin settings first'
      exit 1
    end

    identifier = ENV['PROJECT'].to_s.strip
    projects = identifier.empty? ? Project.active.to_a : Project.where(:identifier => identifier).to_a
    if projects.empty?
      warn "no project matched #{identifier.inspect}"
      exit 1
    end

    projects.each do |project|
      counts = RedmineSensei::Retriever.new.index!(:project => project, :identity => User.current)
      puts format('%-30s issues=%d comments=%d wiki=%d attachments=%d', project.identifier,
                  counts[:issue], counts[:comment], counts[:wiki], counts[:attachment])
    end
  end

  desc 'Search the index (Q=text, PROJECT=identifier optional, LIMIT=n)'
  task :search => :environment do
    query = ENV['Q'].to_s.strip
    if query.empty?
      warn 'pass Q="some words"'
      exit 1
    end

    project = ENV['PROJECT'].to_s.strip
    project = Project.find_by(:identifier => project) unless project.empty?
    limit = ENV['LIMIT'].to_i
    limit = 10 if limit <= 0

    hits = RedmineSensei::Retriever.new.search(query, :identity => User.current,
                                                      :project => project, :limit => limit)
    if hits.empty?
      puts 'no matches'
      next
    end

    hits.each do |hit|
      puts format('%-8s %-6s %-6.3f %s', hit.kind, hit.record_id, hit.score, hit.title)
    end
  end

end
