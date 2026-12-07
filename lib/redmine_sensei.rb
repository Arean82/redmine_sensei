# frozen_string_literal: true

module RedmineSensei
  VERSION = '1.0.0'

  # Rails' thread-local store is per-thread and reset per test, unlike a class
  # variable, so a failed run can never leave the suppression flag stuck on for
  # the next request served by that thread.
  SUPPRESSION_KEY = :redmine_sensei_applying

  # Fields a proposal may ever contain. Anything outside this list is dropped
  # before it reaches a model, so a hallucinated key cannot reach the database.
  FIELDS = %w[subject description priority_id assigned_to_id tracker_id status_id].freeze

  # Subset that a rule may auto-apply without human review: values that are
  # either free text or an id already validated against the project.
  AUTO_APPLYABLE_FIELDS = %w[description priority_id assigned_to_id].freeze

  # Every setting the plugin reads, with the value used when it is missing.
  # Merged into what Redmine returns, so an installation upgraded from an older
  # version never sees a nil for a setting that did not exist yet.
  DEFAULT_SETTINGS = {
    'enabled' => '0',
    'endpoint' => '',
    'api_key' => '',
    'model' => '',
    'temperature' => '0.2',
    'request_timeout' => '60',
    'max_pending_proposals' => '3',
    'retention_days' => '90',
    'last_pruned_at' => '',
    'dry_run' => '0',
    'system_instructions' => ''
  }.freeze

  # Lets an operator keep the key out of the database entirely.
  API_KEY_ENV = 'REDMINE_SENSEI_API_KEY'

  class << self
    def settings
      DEFAULT_SETTINGS.merge(stored_settings)
    end

    def stored_settings
      value = Setting.plugin_redmine_sensei
      value.is_a?(Hash) ? value.stringify_keys : {}
    end

    def enabled?
      settings['enabled'].to_s == '1'
    end

    def dry_run?
      settings['dry_run'].to_s == '1'
    end

    def system_instructions
      settings['system_instructions'].to_s.strip
    end

    def context_providers
      @context_providers ||= {}
    end

    def register_context_provider(name, &block)
      context_providers[name.to_sym] = block if block_given?
    end

    # The environment wins over the stored value, so a deployment can inject the
    # key without writing it to the settings table.
    def api_key
      from_env = ENV[API_KEY_ENV].to_s.strip
      return from_env if from_env.present?

      settings['api_key'].to_s.strip
    end

    # Each reader takes the settings hash it should read, so a caller holding a
    # resolved snapshot (the HTTP client does) does not silently read a different
    # value from the database mid-request.
    def max_pending_proposals(source = settings)
      positive_integer(source['max_pending_proposals'], 3)
    end

    def request_timeout(source = settings)
      positive_integer(source['request_timeout'], 60)
    end

    def retention_days(source = settings)
      positive_integer(source['retention_days'], 90)
    end

    def temperature(source = settings)
      value = Float(source['temperature'].to_s.strip)
      value.clamp(0.0, 2.0)
    rescue ArgumentError, TypeError
      0.2
    end

    # Written by the Prune now action, shown on the settings page. Parsed
    # defensively because the value travels through a settings form.
    def last_pruned_at(source = settings)
      raw = source['last_pruned_at'].to_s.strip
      return nil if raw.empty?

      Time.zone.parse(raw)
    rescue ArgumentError
      nil
    end

    def label(field)
      I18n.t("sensei.field.#{field}", default: field.to_s)
    end

    # Runs the block with change dispatch disabled. Issue updates made inside it
    # cannot trigger another analysis, which is what keeps apply from looping.
    def without_dispatch
      previous = Thread.current[SUPPRESSION_KEY]
      Thread.current[SUPPRESSION_KEY] = true
      yield
    ensure
      Thread.current[SUPPRESSION_KEY] = previous
    end

    def dispatch_suppressed?
      Thread.current[SUPPRESSION_KEY] == true
    end

    private

    def positive_integer(raw, fallback)
      value = Integer(raw.to_s.strip, 10)
      value.positive? ? value : fallback
    rescue ArgumentError, TypeError
      fallback
    end
  end
end
