# frozen_string_literal: true

require 'net/http'
require 'uri'
require 'json'

module RedmineSensei
  # Where vectors live. The database table is always written — it is the source
  # of truth and the only thing that survives a misconfigured external store — and
  # an external store is an optional mirror that answers the search.
  module VectorStores
    class Error < StandardError; end

    module_function

    def for(settings = RedmineSensei.settings)
      name = settings['vector_store'].to_s.strip
      return Qdrant.new(settings) if name == 'qdrant'

      Internal.new(settings)
    end

    # The default: vectors in sensei_index_entries, compared in Ruby.
    class Internal
      def initialize(_settings = {})
      end

      def name
        'internal'
      end

      def mirror(_entry, _vector)
        true
      end

      def search(_query_vector, _limit, project: nil)
        nil
      end
    end

    # Qdrant over its REST API. Points are keyed by the local row id, so a
    # re-index updates in place instead of duplicating.
    class Qdrant
      TIMEOUT = 5

      def initialize(settings = {})
        @settings = settings
      end

      def name
        'qdrant'
      end

      def url
        from_env = ENV['REDMINE_SENSEI_QDRANT_URL'].to_s.strip
        return from_env if from_env.present?

        @settings['qdrant_url'].to_s.strip
      end

      def collection
        from_env = ENV['REDMINE_SENSEI_QDRANT_COLLECTION'].to_s.strip
        return from_env if from_env.present?

        value = @settings['qdrant_collection'].to_s.strip
        value.empty? ? 'redmine_sensei' : value
      end

      def api_key
        from_env = ENV['REDMINE_SENSEI_QDRANT_API_KEY'].to_s.strip
        return from_env if from_env.present?

        RedmineSensei.decrypt_api_key(@settings['qdrant_api_key'].to_s.strip)
      end

      def configured?
        !url.empty?
      end

      def mirror(entry, vector)
        return false unless configured?
        return false if vector.nil? || vector.empty?

        ensure_collection(vector.length)
        response = request(:put, '/collections/%s/points?wait=true' % collection,
                           :points => [{ :id => entry.id, :vector => vector,
                                         :payload => payload_for(entry) }])
        response.is_a?(Net::HTTPSuccess)
      rescue StandardError => e
        Rails.logger.warn("redmine_sensei: qdrant upsert failed: #{e.class}: #{e.message}")
        false
      end

      # Returns nil when the store cannot answer, so the caller falls back to the
      # local comparison instead of returning nothing.
      def search(query_vector, limit, project: nil)
        return nil unless configured?
        return nil if query_vector.nil? || query_vector.empty?

        body = { :vector => query_vector, :limit => limit, :with_payload => true }
        body[:filter] = { :must => [{ :key => 'project_id', :match => { :value => project.id } }] } if project
        response = request(:post, '/collections/%s/points/search' % collection, body)
        return nil unless response.is_a?(Net::HTTPSuccess)

        parsed = JSON.parse(response.body)
        Array(parsed['result']).map { |row| row['payload'] || {} }
      rescue StandardError => e
        Rails.logger.warn("redmine_sensei: qdrant search failed: #{e.class}: #{e.message}")
        nil
      end

      def ensure_collection(size)
        return if @ensured
        return @ensured = true if collection_exists?

        response = request(:put, '/collections/%s' % collection,
                           :vectors => { :size => size, :distance => 'Cosine' })
        @ensured = response.is_a?(Net::HTTPSuccess)
      end

      def collection_exists?
        response = request(:get, '/collections/%s' % collection)
        response.is_a?(Net::HTTPSuccess)
      end

      def payload_for(entry)
        { :kind => entry.kind, :record_id => entry.record_id, :issue_id => entry.issue_id,
          :project_id => entry.project_id, :title => entry.title.to_s,
          :snippet => entry.snippet.to_s }
      end

      def request(method, path, body = nil)
        uri = URI.parse("#{url.chomp('/')}#{path}")
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == 'https'
        http.open_timeout = TIMEOUT
        http.read_timeout = TIMEOUT

        klass = case method
                when :put then Net::HTTP::Put
                when :post then Net::HTTP::Post
                else Net::HTTP::Get
                end
        request = klass.new(uri.request_uri)
        request['Content-Type'] = 'application/json'
        key = api_key
        request['api-key'] = key unless key.empty?
        request.body = body.to_json if body
        http.request(request)
      end
    end
  end
end
