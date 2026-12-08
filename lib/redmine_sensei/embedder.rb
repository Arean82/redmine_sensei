# frozen_string_literal: true

module RedmineSensei
  # Semantic neighbours without a database extension and without a gem.
  #
  # Vectors come from the provider's embeddings endpoint and are cached in
  # sensei_embeddings. Similarity is cosine, computed here over a bounded
  # candidate set, which is enough for "is this a duplicate" and for retrieval
  # of past issues. Everything fails open: no endpoint, no model or a provider
  # error means the analysis simply runs without semantic context.
  class Embedder
    CACHE_ROWS = 500
    MIN_TEXT_LENGTH = 3

    Neighbour = Struct.new(:issue_id, :subject, :status_id, :score, keyword_init: true)

    def initialize(settings = RedmineSensei.settings, client: nil)
      @settings = settings
      @client = client
    end

    def available?
      model.present? && endpoint_present? && api_key_present? && protocol_supports_embeddings?
    end

    # Issues closest to `issue` inside one project, best first. Closed issues
    # make good few-shot examples; open ones are duplicate candidates.
    def neighbours(issue, identity, limit: RedmineSensei.similarity_examples)
      return [] unless available?
      return [] if issue.project.nil?

      target = vector_for(issue)
      return [] if target.nil?

      candidates = candidate_issues(issue, identity)
      scored = candidates.filter_map do |candidate|
        values = vector_for(candidate)
        next if values.nil?

        score = self.class.cosine(target, values)
        Neighbour.new(:issue_id => candidate.id, :subject => candidate.subject,
                      :status_id => candidate.status_id, :score => score)
      end

      scored.sort_by { |n| -n.score }
            .select { |n| n.score >= threshold }
            .first(limit)
    rescue StandardError => e
      Rails.logger.warn("redmine_sensei: semantic neighbours unavailable: #{e.class}: #{e.message}")
      []
    end

    def vector_for(issue)
      record = SenseiEmbedding.find_by(:issue_id => issue.id, :model => model)
      if record && record.source_updated_on.to_s == issue.updated_on.to_s
        values = record.vector_values
        return values if values.any?
      end

      values = client.embed(text_for(issue), :model => model)
      return nil if values.nil? || values.length < 2

      record ||= SenseiEmbedding.new(:issue_id => issue.id, :model => model)
      record.source_updated_on = issue.updated_on.to_s
      record.vector_values = values
      record.save!
      values
    end

    def text_for(issue)
      text = "#{issue.tracker&.name}: #{issue.subject}\n#{issue.description}"
      text.length < MIN_TEXT_LENGTH ? nil : text
    end

    # Candidates are the project's other issues the rule author may see, newest
    # first, bounded: an unbounded scan would embed a whole project on the first
    # analysis. Closed issues are included on purpose, they are the best examples.
    def candidate_issues(issue, identity)
      Issue.visible(identity)
           .where(:project_id => issue.project_id)
           .where.not(:id => issue.id)
           .order(:updated_on => :desc)
           .limit(CACHE_ROWS)
           .to_a
    end

    # Cosine similarity. Returns 0.0 for zero-length or mismatched vectors
    # rather than raising, because a provider may change dimensions.
    def self.cosine(left, right)
      return 0.0 if left.empty? || right.empty? || left.length != right.length

      dot = 0.0
      left_norm = 0.0
      right_norm = 0.0
      left.each_index do |index|
        a = left[index].to_f
        b = right[index].to_f
        dot += a * b
        left_norm += a * a
        right_norm += b * b
      end
      return 0.0 if left_norm.zero? || right_norm.zero?

      (dot / (Math.sqrt(left_norm) * Math.sqrt(right_norm))).round(4)
    end

    private

    def client
      @client ||= LlmClient.new(@settings)
    end

    def model
      @settings['embedding_model'].to_s.strip
    end

    def threshold
      RedmineSensei.similarity_threshold(@settings)
    end

    def endpoint_present?
      @settings['endpoint'].to_s.strip.length.positive?
    end

    # A protocol without an embeddings API (native Claude) makes retrieval and
    # semantic context unavailable, rather than sending a request that cannot
    # succeed.
    def protocol_supports_embeddings?
      RedmineSensei.protocol(@settings).supports_embeddings?
    end

    def api_key_present?
      return true if ENV[RedmineSensei::API_KEY_ENV].to_s.strip.length.positive?

      # Decrypted, so a stale ciphertext from a rotated secret_key_base does not
      # read as "configured" and then fail every call with a 401.
      RedmineSensei.decrypt_api_key(@settings['api_key'].to_s.strip).length.positive?
    end
  end
end
