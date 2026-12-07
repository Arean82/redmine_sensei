# frozen_string_literal: true

require 'yaml'

module RedmineSensei
  # Regression harness over recorded model answers.
  #
  # A case names an issue and gives the JSON a model once returned. The harness
  # replays it through the real pipeline — prompt, policy, duplicate check,
  # confidence — and asserts the outcome. It measures the deterministic half of
  # the system, not the model: change the policy, the prompt scaffolding or the
  # confidence handling and a case fails before a reviewer notices.
  #
  # Usage: rake redmine_sensei:evaluate CASES=test/fixtures/evaluation/cases.yml
  class Evaluation
    class ReplayClient
      attr_reader :calls

      def initialize(content, configured: true)
        @content = content
        @configured = configured
        @calls = []
      end

      def configured?
        @configured
      end

      def chat(messages, model: nil, fallback_model: nil, schema: nil)
        @calls << messages
        LlmClient::Response.new(:content => @content, :model => model || 'replay-model',
                                :prompt_tokens => 1, :completion_tokens => 1, :latency_ms => 1)
      end

      def embed(_text, model:)
        nil
      end
    end

    Case = Struct.new(:name, :passed, :detail, keyword_init: true)

    def initialize(path)
      @path = path
    end

    def cases
      @cases ||= YAML.load_file(@path) || []
    end

    def run
      cases.map { |entry| run_case(entry) }
    end

    def run_case(entry)
      rule = build_rule(entry)
      issue = Issue.find_by(:id => entry['issue_id'])
      return failed(entry, 'issue not found') if issue.nil?

      client = ReplayClient.new(entry['response'].to_json)
      proposal = Analyzer.new(:rule => rule, :issue => issue, :client => client).call
      check(entry, proposal)
    rescue StandardError => e
      failed(entry, "#{e.class}: #{e.message}")
    ensure
      rule&.destroy
    end

    private

    def build_rule(entry)
      SenseiRule.create!(
        :name => "eval-#{entry['name']}",
        :trigger_event => 'issue_created',
        :instruction => entry['instruction'].to_s,
        :allowed_fields => Array(entry['allowed_fields']),
        :auto_apply => false
      )
    end

    def check(entry, proposal)
      expected = entry['expect'] || {}
      wanted_status = expected['proposal_status'].to_s
      wanted_status = 'pending' if wanted_status.empty?

      actual = proposal.nil? ? 'none' : proposal.status
      return failed(entry, "expected proposal #{wanted_status}, got #{actual}") if actual != wanted_status

      fields = expected['fields']
      if fields.is_a?(Array) && proposal
        missing = fields - proposal.changes.keys
        return failed(entry, "missing fields #{missing.inspect}") if missing.any?
      end

      minimum = expected['min_confidence']
      if minimum && proposal && proposal.min_confidence.to_i < minimum.to_i
        return failed(entry, "confidence #{proposal.min_confidence} below #{minimum}")
      end

      Case.new(:name => entry['name'], :passed => true, :detail => 'ok')
    end

    def failed(entry, detail)
      Case.new(:name => entry['name'], :passed => false, :detail => detail)
    end
  end
end
