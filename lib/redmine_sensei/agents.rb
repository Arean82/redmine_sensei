# frozen_string_literal: true

module RedmineSensei
  # A small planner/worker split for one analysis.
  #
  # The leader never decides what is allowed: it only partitions the fields the
  # rule already permits, asks one worker per group, and merges the answers. The
  # merged JSON then goes through exactly the same Policy filter and approval path
  # as a single call, so multi-agent mode cannot widen what a rule may change.
  module Agents
    # Groups are chosen so a worker's prompt stays small and its answer stays
    # checkable: free text, ids, and custom fields do not belong in one prompt.
    GROUPS = {
      'text' => %w[subject description],
      'references' => %w[priority_id assigned_to_id tracker_id status_id category_id],
      'project' => %w[name description]
    }.freeze

    module_function

    def enabled?(settings = RedmineSensei.settings)
      settings['multi_agent'].to_s == '1'
    end

    # Fields the rule allows, grouped; anything not in a known group lands in
    # "other" so no allowed field can be silently dropped.
    def plan(allowed_fields)
      buckets = Hash.new { |hash, key| hash[key] = [] }
      Array(allowed_fields).map(&:to_s).each do |field|
        group = GROUPS.find { |_name, fields| fields.include?(field) }
        key = group ? group.first : 'other'
        buckets[key] << field
      end
      buckets.to_h
    end

    class Leader
      def initialize(analyzer, run)
        @analyzer = analyzer
        @run = run
      end

      # Returns a Response whose content is one merged JSON object, so the caller
      # keeps a single parsing path.
      def call
        groups = Agents.plan(@analyzer.rule.allowed_fields)
        return nil if groups.empty?

        merged = {}
        groups.each do |name, fields|
          next if fields.empty?

          partial = FieldAgent.new(@analyzer, @run, name, fields).call
          next if partial.nil?

          partial.each do |field, value|
            # First writer wins: an overlap between groups must not flip a value
            # depending on hash order.
            merged[field] = value unless merged.key?(field)
          end
        end

        LlmClient::Response.new(:content => merged.to_json, :model => @run.model,
                                :prompt_tokens => @run.prompt_tokens,
                                :completion_tokens => @run.completion_tokens,
                                :latency_ms => @run.latency_ms)
      end
    end

    class FieldAgent
      def initialize(analyzer, run, group, fields)
        @analyzer = analyzer
        @run = run
        @group = group
        @fields = fields
      end

      def call
        response = @analyzer.client.chat(messages, :model => @analyzer.routed_model,
                                                  :fallback_model => @analyzer.fallback_model)
        @run.update!(:completion_tokens => @run.completion_tokens.to_i + response.completion_tokens.to_i)
        picked = JsonReader.extract_object(response.content)
        return nil unless picked.is_a?(Hash)

        changes = picked['changes'].is_a?(Hash) ? picked['changes'] : picked
        # Only the fields this worker was given can come back.
        changes.select { |field, _value| @fields.include?(field.to_s) }
      rescue LlmClient::Error => e
        Rails.logger.warn("redmine_sensei: worker #{@group} failed: #{e.message}")
        nil
      end

      private

      def messages
        [
          { :role => 'system',
            :content => 'You are one worker in a larger analysis. Answer only for the fields ' \
                        "you are given, and answer with JSON: {\"changes\": {\"field\": value}}." },
          { :role => 'user',
            :content => "Fields: #{@fields.join(', ')}\n\nIssue #{@analyzer.issue.id}: " \
                        "#{@analyzer.issue.subject}\n\n#{@analyzer.issue.description}" }
        ]
      end
    end
  end
end
