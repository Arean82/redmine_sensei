# frozen_string_literal: true

require 'securerandom'

module RedmineSensei
  VERSION = '1.6.2'

  # Rails' thread-local store is per-thread and reset per test, unlike a class
  # variable, so a failed run can never leave the suppression flag stuck on for
  # the next request served by that thread.
  SUPPRESSION_KEY = :redmine_sensei_applying

  # Fields a proposal may ever contain. Anything outside this list is dropped
  # before it reaches a model, so a hallucinated key cannot reach the database.
  FIELDS = %w[subject description priority_id assigned_to_id tracker_id status_id category_id].freeze

  # Subset that a rule may auto-apply without human review: values that are
  # either free text or an id already validated against the project.
  AUTO_APPLYABLE_FIELDS = %w[description priority_id assigned_to_id].freeze

  # Prefix for issue custom fields, matching Redmine's own parameter naming:
  # "cf_7" is the custom field with id 7. A rule can only allow a custom field
  # that exists, so a typo is dropped instead of becoming an unreachable field.
  CUSTOM_FIELD_PREFIX = 'cf_'

  # Project custom fields get their own prefix. Sharing cf_ would make a field name
  # ambiguous — the same number identifies an issue field and a project field — and
  # Policy would validate one against the other.
  PROJECT_CUSTOM_FIELD_PREFIX = 'pcf_'

  # Project columns a rule may propose. Deliberately short: the rest of a project
  # (identifier, parent, status, sharing) changes meaning for everything below it,
  # which is not something a model should suggest from a single issue.
  PROJECT_FIELDS = %w[name description].freeze

  # What a rule writes to. A project rule cannot touch issues and the reverse, so
  # one proposal has exactly one write target.
  TARGETS = %w[issue project].freeze
  DEFAULT_TARGET = 'issue'

  # Every setting the plugin reads, with the value used when it is missing.
  # Merged into what Redmine returns, so an installation upgraded from an older
  # version never sees a nil for a setting that did not exist yet.
  DEFAULT_SETTINGS = {
    'enabled' => '0',
    'endpoint' => '',
    'api_key' => '',
    'model' => '',
    'protocol' => 'auto',
    'max_output_tokens' => '1024',
    'temperature' => '0.2',
    'request_timeout' => '60',
    'max_pending_proposals' => '3',
    'retention_days' => '90',
    'max_prompt_journals' => '5',
    'last_pruned_at' => '',
    'dry_run' => '0',
    'store_prompts' => '0',
    'system_instructions' => '',
    'daily_call_limit' => '0',
    'daily_token_limit' => '0',
    'scheduled_batch_limit' => '50',
    'mcp_enabled' => '0',
    'mcp_chat_enabled' => '0',
    'mcp_instructions' => '',
    'mcp_server_token' => '',
    'multi_agent' => '0',
    'vector_store' => 'internal',
    'qdrant_url' => '',
    'qdrant_collection' => 'redmine_sensei',
    'qdrant_api_key' => '',
    'mcp_client_enabled' => '0',
    'mcp_client_url' => '',
    'mcp_client_servers' => '[]',
    'mcp_client_token' => '',
    'mcp_client_timeout' => '5',
    'mcp_client_prefix' => 'mcp__',
    'mcp_client_cache_minutes' => '10',
    'mcp_client_read_only' => '1',
    'bedrock_envelope_tools' => '1',
    'bedrock_converse_tools' => '1',
    'self_critique' => '0',
    'model_fast' => '',
    'model_fallback' => '',
    'auto_apply_min_confidence' => '0',
    'learn_from_feedback' => '1',
    'feedback_example_limit' => '5',
    'mode' => 'default',
    'mode_seen' => '',
    'semantic_context' => '0',
    'embedding_model' => '',
    'similarity_threshold' => '0.80',
    'similarity_examples' => '5',
    'max_tool_calls' => '4',
    'tool_timeout' => '5',
    'user_daily_call_limit' => '0'
  }.freeze

  # Reasons an analysis can be started outside an issue save. They are not rule
  # triggers: a manual or scheduled run applies every enabled rule of the
  # project, whatever its trigger_event is. Without this distinction those runs
  # matched no rule at all, because for_event builds "issue_<event>".
  MANUAL_EVENTS = %w[manual scheduled].freeze

  # Two capability levels behind the on/off switch. `enabled` decides whether the
  # plugin runs at all; `mode` decides how far it reaches. Mode changes what is
  # shown and what may be read, never whether a write is validated.
  MODES = %w[default ai_first].freeze
  DEFAULT_MODE = 'default'

  # Lets an operator keep the key out of the database entirely.
  API_KEY_ENV = 'REDMINE_SENSEI_API_KEY'

  # Marks a stored key as ciphertext. The prefix is what makes the readers
  # idempotent: a value that already starts with it is never encrypted twice.
  ENCRYPTED_PREFIX = 'enc:'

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

    def manual_event?(event)
      MANUAL_EVENTS.include?(event.to_s)
    end

    def custom_field_field?(field)
      field.to_s.start_with?(CUSTOM_FIELD_PREFIX)
    end

    def custom_field_id(field)
      return nil unless custom_field_field?(field)

      Integer(field.to_s.delete_prefix(CUSTOM_FIELD_PREFIX), 10)
    rescue ArgumentError, TypeError
      nil
    end

    def project_custom_field_field?(field)
      field.to_s.start_with?(PROJECT_CUSTOM_FIELD_PREFIX)
    end

    def project_custom_field_id(field)
      return nil unless project_custom_field_field?(field)

      Integer(field.to_s.delete_prefix(PROJECT_CUSTOM_FIELD_PREFIX), 10)
    rescue ArgumentError, TypeError
      nil
    end

    def project_custom_field_for(field)
      id = project_custom_field_id(field)
      return nil if id.nil?

      ProjectCustomField.find_by(:id => id)
    end

    # A project column, or a project custom field that exists.
    def valid_project_field?(field, custom_field_ids: nil)
      name = field.to_s
      return PROJECT_FIELDS.include?(name) unless project_custom_field_field?(name)

      ids = custom_field_ids || ProjectCustomField.pluck(:id)
      ids.include?(project_custom_field_id(name))
    end

    # Valid for either target. Used when reading a stored list, because the target
    # may not have been set when the list was written; the rule validation is what
    # rejects a mismatch.
    def valid_field_for_any_target?(field)
      valid_field?(field) || valid_project_field?(field)
    end

    def project_field_choices
      PROJECT_FIELDS + ProjectCustomField.order(:id).map { |field| "#{PROJECT_CUSTOM_FIELD_PREFIX}#{field.id}" }
    end

    # The choices a rule form offers, which depend on what the rule writes to.
    def allowed_field_choices_for(target = DEFAULT_TARGET)
      target.to_s == 'project' ? project_field_choices : allowed_field_choices
    end

    def custom_field_for(field)
      id = custom_field_id(field)
      return nil if id.nil?

      IssueCustomField.find_by(:id => id)
    end

    # A base field, or an issue custom field that exists.
    def valid_field?(field, custom_field_ids: nil)
      name = field.to_s
      return FIELDS.include?(name) unless custom_field_field?(name)

      ids = custom_field_ids || IssueCustomField.pluck(:id)
      ids.include?(custom_field_id(name))
    end

    # Everything a rule may choose from: the base fields plus the issue custom
    # fields, ordered so the form is stable between requests.
    def allowed_field_choices
      FIELDS + IssueCustomField.order(:id).map { |field| "#{CUSTOM_FIELD_PREFIX}#{field.id}" }
    end

    def field_label(field)
      if custom_field_field?(field)
        field_record = custom_field_for(field)
        return field_record.name if field_record

        return "#{field} (missing)"
      end

      label(field)
    end

    # Upper bound on issues analysed by one scheduled sweep, so a cron entry
    # cannot turn into an unbounded run.
    # A second call that reviews the first answer before it becomes a proposal.
    def self_critique?(source = settings)
      source['self_critique'].to_s == '1'
    end

    # A cheaper model for classification rules, where the answer is a single id.
    def fast_model(source = settings)
      source['model_fast'].to_s.strip
    end

    # Tried once when the primary model refuses or the provider throttles.
    def fallback_model(source = settings)
      source['model_fallback'].to_s.strip
    end

    # Percent, 0 means no threshold. Auto-apply is refused below this.
    def auto_apply_min_confidence(source = settings)
      value = source['auto_apply_min_confidence'].to_s.strip
      return 0 if value.empty?

      number = Integer(value, 10)
      number.negative? ? 0 : [number, 100].min
    rescue ArgumentError
      0
    end

    # Past decisions are shown to the model as examples: rejections as things
    # not to repeat, approvals as the house style. On by default because it is
    # the only feedback signal the plugin collects that a model can learn from.
    def learn_from_feedback?(source = settings)
      source['learn_from_feedback'].to_s == '1'
    end

    # How many past decisions of each kind are pasted into the prompt.
    def feedback_example_limit(source = settings)
      value = source['feedback_example_limit'].to_s.strip
      return 5 if value.empty?

      number = Integer(value, 10)
      number.negative? ? 0 : [number, 20].min
    rescue ArgumentError
      5
    end

    # The stored value is normalised on read: an unknown or missing mode is the
    # default one, so an installation upgraded from a version without modes never
    # gets an undefined state.
    def mode(source = settings)
      value = source['mode'].to_s
      MODES.include?(value) ? value : DEFAULT_MODE
    end

    def default_mode?(source = settings)
      mode(source) == 'default'
    end

    def ai_first?(source = settings)
      mode(source) == 'ai_first'
    end

    # Capabilities that only exist in AI-first mode. They are deliberately false
    # while the components behind them are still being built, so a mode switch
    # can never expose half a feature.
    def skills?(source = settings)
      ai_first?(source) && false
    end

    def chat?(source = settings)
      ai_first?(source) && false
    end

    def retrieval?(source = settings)
      ai_first?(source) && false
    end

    # True once an AI-first part exists that needs a surface on every page. Kept
    # as one predicate so the layout hook asks this instead of guessing.
    def global_surface?(source = settings)
      chat?(source)
    end

    # Semantic context is opt-in: it needs an embedding model and it sends issue
    # text to the provider a second time.
    def semantic_context?(source = settings)
      source['semantic_context'].to_s == '1'
    end

    # Cosine similarity above which a neighbour is shown. 0..1, two decimals.
    def similarity_threshold(source = settings)
      value = Float(source['similarity_threshold'].to_s.strip)
      value.clamp(0.0, 1.0)
    rescue ArgumentError, TypeError
      0.8
    end

    # How many neighbours are shown and used as examples.
    def similarity_examples(source = settings)
      value = source['similarity_examples'].to_s.strip
      return 5 if value.empty?

      number = Integer(value, 10)
      number.negative? ? 0 : [number, 20].min
    rescue ArgumentError
      5
    end

    # Upper bound on tool calls in one analysis. 0 disables the tool loop even if
    # a rule names tools, which is the safe way to turn tools off in a hurry.
    def max_tool_calls(source = settings)
      value = source['max_tool_calls'].to_s.strip
      return 4 if value.empty?

      number = Integer(value, 10)
      number.negative? ? 0 : [number, 20].min
    rescue ArgumentError
      4
    end

    # Seconds a single tool may take before it is abandoned.
    def tool_timeout(source = settings)
      value = source['tool_timeout'].to_s.strip
      return 5 if value.empty?

      number = Integer(value, 10)
      number.positive? ? [number, 60].min : 5
    rescue ArgumentError
      5
    end

    # Per-user daily ceiling for the assistant. 0 means no ceiling; the plugin
    # budget still applies.
    def user_daily_call_limit(source = settings)
      value = source['user_daily_call_limit'].to_s.strip
      return 0 if value.empty?

      number = Integer(value, 10)
      number.negative? ? 0 : number
    rescue ArgumentError
      0
    end

    # True when a rule only proposes ids that classification can settle.
    def classification_rule?(rule)
      fields = rule.allowed_fields
      fields.any? && (fields - %w[tracker_id category_id priority_id]).empty?
    end

    def store_prompts?(source = settings)
      source['store_prompts'].to_s == '1'
    end

    def scheduled_batch_limit(source = settings)
      positive_integer(source['scheduled_batch_limit'], 50)
    end

    def mcp_enabled?(source = settings)
      source['mcp_enabled'].to_s == '1'
    end

    def mcp_chat_enabled?(source = settings)
      source['mcp_chat_enabled'].to_s == '1'
    end

    # A token the administrator generates on the MCP tab so another plugin can call
    # this endpoint without using a user's Redmine API key. Empty until generated.
    def generate_mcp_server_token
      SecureRandom.hex(24)
    end

    def mcp_server_token(source = settings)
      decrypt_api_key(source['mcp_server_token'].to_s.strip)
    end

    def mcp_server_token?(raw, source = settings)
      expected = mcp_server_token(source)
      given = raw.to_s.strip
      return false if expected.empty? || given.empty?
      return false unless expected.bytesize == given.bytesize

      result = 0
      expected.bytes.each_with_index { |byte, index| result |= byte ^ given.getbyte(index) }
      result.zero?
    end

    def daily_call_limit(source = settings)
      non_negative_integer(source['daily_call_limit'])
    end

    def daily_token_limit(source = settings)
      non_negative_integer(source['daily_token_limit'])
    end

    def dry_run?
      settings['dry_run'].to_s == '1'
    end

    def system_instructions
      settings['system_instructions'].to_s.strip
    end

    # Extra prompt sections contributed by other plugins. Each provider is a
    # block receiving (issue, rule) and returning text; see docs/ARCHITECTURE.md.
    def context_providers
      @context_providers ||= {}
    end

    def register_context_provider(name, &block)
      return unless block_given?

      context_providers[name.to_sym] = block
    end

    # Skills: a rule may be bound to one of these by its skill_key. Code skills
    # come from other plugins or from this one; database skills are edited in the
    # admin screen. Same reload contract as the context providers below.
    def register_skill(key, **options)
      SkillRegistry.register(key, **options)
    end

    # Distinct from skills? above, which answers "does this mode expose skills".
    def registered_skills
      SkillRegistry.all
    end

    def skill(key)
      SkillRegistry.fetch(key)
    end

    def skill?(key)
      SkillRegistry.exists?(key)
    end

    def reset_skills!
      SkillRegistry.reset!
    end

    # A wire format contributed by another plugin. The adapter is a module or
    # object answering url, headers, body, parse, no_content?, deltas, models_url,
    # parse_models and the supports_* predicates; see docs/PROTOCOLS.md.
    def register_protocol(name, adapter)
      Protocols.register(name, adapter)
    end

    # Tells auto-detection which endpoint host belongs to a contributed protocol.
    def register_protocol_host(host, name)
      Protocols.register_host(host, name)
    end

    def protocol_names
      Protocols.names
    end

    def reset_protocols!
      Protocols.reset_custom!
    end

    # Called by Redmine's to_prepare block on every reload in development: a
    # block captured before the reload may refer to constants that were replaced,
    # so the registry is rebuilt from scratch by the plugins that re-register.
    def reset_context_providers!
      @context_providers = {}
    end

    # Wire format: auto detects from the endpoint host, or an operator pins it.
    def protocol_name(source = settings)
      value = source['protocol'].to_s.strip
      return value if Protocols.known?(value)

      Protocols.detect(source['endpoint'].to_s)
    end

    def protocol(source = settings)
      Protocols.adapter(protocol_name(source))
    end

    def max_output_tokens(source = settings)
      positive_integer(source['max_output_tokens'], 1024)
    end

    # The environment wins over the stored value, so a deployment can inject the
    # key without writing it to the settings table.
    # AWS Bedrock credentials. The environment wins, so a deployment can inject
    # them without writing them to the settings table; the stored values are
    # encrypted exactly like the provider key.
    def aws_access_key
      from_env = ENV['REDMINE_SENSEI_AWS_ACCESS_KEY'].to_s.strip
      return from_env if from_env.present?

      decrypt_api_key(settings['aws_access_key'].to_s.strip)
    end

    def aws_secret_key
      from_env = ENV['REDMINE_SENSEI_AWS_SECRET_KEY'].to_s.strip
      return from_env if from_env.present?

      decrypt_api_key(settings['aws_secret_key'].to_s.strip)
    end

    def aws_session_token
      from_env = ENV['REDMINE_SENSEI_AWS_SESSION_TOKEN'].to_s.strip
      return from_env if from_env.present?

      settings['aws_session_token'].to_s.strip
    end

    def aws_region
      from_env = ENV['REDMINE_SENSEI_AWS_REGION'].to_s.strip
      return from_env if from_env.present?

      settings['aws_region'].to_s.strip
    end

    def api_key
      from_env = ENV[API_KEY_ENV].to_s.strip
      return from_env if from_env.present?

      decrypt_api_key(settings['api_key'].to_s.strip)
    end

    # Encryption covers one threat: the settings table is copied by database
    # dumps and backups. It does not protect the running server, which holds the
    # key material, so REDMINE_SENSEI_API_KEY remains the stronger option.
    def encrypt_api_key(plain)
      return '' if plain.to_s.strip.empty?
      return plain if encrypted_api_key?(plain)

      "#{ENCRYPTED_PREFIX}#{api_key_encryptor.encrypt_and_sign(plain.to_s.strip)}"
    rescue StandardError
      plain.to_s.strip
    end

    def decrypt_api_key(value)
      return value unless encrypted_api_key?(value)

      api_key_encryptor.decrypt_and_verify(value.delete_prefix(ENCRYPTED_PREFIX))
    rescue StandardError
      ''
    end

    def encrypted_api_key?(value)
      value.to_s.start_with?(ENCRYPTED_PREFIX)
    end

    def api_key_encryptor
      key = ActiveSupport::KeyGenerator.new(Rails.application.secret_key_base).generate_key('redmine_sensei_api_key', 32)
      ActiveSupport::MessageEncryptor.new(key)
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

    # How many recent comments go into the prompt. Capped so a busy issue cannot
    # turn one analysis into a large, expensive request.
    def max_prompt_journals(source = settings)
      positive_integer(source['max_prompt_journals'], 5)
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

    # Multi-value custom fields come back as arrays whose order is not stable, so
    # two equal sets must compare equal.
    def comparable_value(value)
      return nil if value.nil?
      return value.map(&:to_s).sort if value.is_a?(Array)

      value.to_s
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

    # 0 is a meaningful value here ("no limit"), so it is allowed through.
    def non_negative_integer(raw)
      value = Integer(raw.to_s.strip, 10)
      value.negative? ? 0 : value
    rescue ArgumentError, TypeError
      0
    end

    def positive_integer(raw, fallback)
      value = Integer(raw.to_s.strip, 10)
      value.positive? ? value : fallback
    rescue ArgumentError, TypeError
      fallback
    end
  end
end
