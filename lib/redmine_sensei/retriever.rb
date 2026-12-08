# frozen_string_literal: true

module RedmineSensei
  # Visibility-aware retrieval across issues, their comments and wiki pages.
  #
  # Two steps, deliberately separate: `index!` writes vectors, `search` reads
  # them. Indexing is explicit because it costs provider calls, and a plugin must
  # never quietly spend an administrator's budget in the background.
  #
  # Search filters by what the asking user may see *before* comparing vectors, so
  # a private issue can never surface — not even as a score.
  class Retriever
    Hit = Struct.new(:kind, :record_id, :issue_id, :title, :snippet, :score, keyword_init: true)

    MAX_CANDIDATES = 2000
    BATCH = 200

    def initialize(settings = RedmineSensei.settings, client: nil, vector_store: nil)
      @settings = settings
      @client = client || LlmClient.new(settings)
      @vector_store = vector_store || VectorStores.for(settings)
    end

    def available?
      return false if model.empty?
      return false if @settings['endpoint'].to_s.strip.empty?

      RedmineSensei.protocol(@settings).supports_embeddings?
    end

    # Indexes everything in one project the given user may read. Returns counts.
    def index!(project:, identity: User.current)
      counts = Hash.new(0)
      issues = Issue.visible(identity).where(:project_id => project.id)
      issues.find_each do |issue|
        counts[:issue] += 1 if index_issue(issue)
        issue.journals.visible(identity).where.not(:notes => [nil, '']).find_each do |journal|
          counts[:comment] += 1 if index_comment(issue, journal)
        end
      end
      counts[:wiki] += index_wiki(project, identity) if wiki_enabled?(project)
      counts[:attachment] += index_attachments(project, identity)
      counts
    end

    # Returns the closest entries the user may read, best first.
    def search(query, identity:, project: nil, limit: 10)
      return [] unless available?

      text = query.to_s.strip
      return [] if text.length < 2

      query_vector = embed(text)
      return [] if query_vector.nil?

      remote = vector_store.search(query_vector, limit, :project => project)
      return hits_from_payloads(remote, identity, project, limit) unless remote.nil?

      entries = candidates(identity, project)
      scored = entries.filter_map do |entry|
        values = entry.values
        next if values.empty? || values.length != query_vector.length

        score = Embedder.cosine(query_vector, values)
        Hit.new(:kind => entry.kind, :record_id => entry.record_id, :issue_id => entry.issue_id,
                :title => entry.title, :snippet => entry.snippet, :score => score)
      end

      scored.sort_by { |hit| -hit.score }.first(limit)
    rescue StandardError => e
      Rails.logger.warn("redmine_sensei: search unavailable: #{e.class}: #{e.message}")
      []
    end

    private

    # Resolved lazily, so a caller that builds the retriever without a store (a
    # test double, an older initializer) still gets the internal one rather than
    # a NoMethodError.
    def vector_store
      @vector_store ||= VectorStores.for(@settings)
    end

    # Payloads carry only ids and text, so the same visibility rule the local
    # path uses still applies: an entry is eligible only when its issue is
    # visible to the asking user.
    def hits_from_payloads(payloads, identity, project, limit)
      visible = Issue.visible(identity)
      visible = visible.where(:project_id => project.id) if project
      visible_ids = visible.pluck(:id).to_set

      payloads.filter_map do |payload|
        issue_id = payload['issue_id']
        kind = payload['kind'].to_s
        next unless kind == 'wiki' || visible_ids.include?(issue_id)

        Hit.new(:kind => kind, :record_id => payload['record_id'], :issue_id => issue_id,
                :title => payload['title'], :snippet => payload['snippet'],
                :score => payload['score'])
      end.first(limit)
    end

    # One visibility query, reused for every candidate: an entry is only eligible
    # when the issue it belongs to is visible to the asking user.
    def candidates(identity, project)
      scope = SenseiIndexEntry.where(:model => model).limit(MAX_CANDIDATES)
      scope = scope.where(:project_id => project.id) if project
      entries = scope.to_a
      return entries if entries.empty?

      visible = Issue.visible(identity)
      visible = visible.where(:project_id => project.id) if project
      visible_ids = visible.pluck(:id).to_set

      entries.select do |entry|
        entry.kind == 'wiki' || (entry.issue_id.present? && visible_ids.include?(entry.issue_id))
      end
    end

    def index_issue(issue)
      upsert('issue', issue.id, :issue_id => issue.id, :project_id => issue.project_id,
                                 :title => issue.subject, :snippet => snippet(issue.description),
                                 :updated_on => issue.updated_on)
    end

    def index_comment(issue, journal)
      upsert('comment', journal.id, :issue_id => issue.id, :project_id => issue.project_id,
                                    :title => issue.subject, :snippet => snippet(journal.notes),
                                    :updated_on => journal.updated_on)
    end

    # Attachment bodies, for the formats Redmine can read without a gem. A PDF or a
    # DOCX is skipped rather than sent as bytes: this plugin adds no parser, and a
    # wrong guess would embed binary noise into every future answer. The name is
    # still part of the issue's own prompt, so a search for a filename keeps working.
    TEXT_ATTACHMENT_EXTENSIONS = %w[txt text md markdown csv log json yml yaml].freeze
    ATTACHMENT_BYTES = 20_000

    def index_attachments(project, identity)
      count = 0
      Attachment.where(:container_type => 'Issue',
                       :container_id => Issue.visible(identity).where(:project_id => project.id).select(:id))
                .includes(:container).find_each do |attachment|
        count += 1 if index_attachment(attachment)
      end
      count
    end

    def index_attachment(attachment)
      text = attachment_text(attachment)
      return false if text.nil?

      issue = attachment.container
      return false unless issue.is_a?(Issue)

      upsert('attachment', attachment.id, :issue_id => issue.id, :project_id => issue.project_id,
                                          :title => attachment.filename, :snippet => snippet(text),
                                          # Attachment has no updated_on: an attachment is
                                          # written once and replaced by a new row.
                                          :updated_on => attachment.created_on)
    end

    def attachment_text(attachment)
      name = attachment.filename.to_s.downcase
      extension = name.include?('.') ? name.split('.').last : ''
      return nil unless TEXT_ATTACHMENT_EXTENSIONS.include?(extension)

      path = attachment.diskfile
      return nil unless File.file?(path)

      File.read(path, ATTACHMENT_BYTES).to_s.dup.force_encoding('UTF-8').scrub
    rescue StandardError => e
      Rails.logger.warn("redmine_sensei: could not read attachment #{attachment.id}: #{e.class}: #{e.message}")
      nil
    end

    def index_wiki(project, identity)
      count = 0
      project.wiki.pages.each do |page|
        next unless page.content
        next unless page.visible?(identity)

        count += 1 if upsert('wiki', page.id, :issue_id => nil, :project_id => project.id,
                                             :title => page.title,
                                             :snippet => snippet(page.content.text),
                                             :updated_on => page.updated_on)
      end
      count
    end

    def upsert(kind, record_id, issue_id:, project_id:, title:, snippet:, updated_on:)
      entry = SenseiIndexEntry.find_or_initialize_by(:kind => kind, :record_id => record_id,
                                                    :model => model)
      return false if entry.persisted? && entry.source_updated_on.to_s == updated_on.to_s

      vector = embed("#{title}\n#{snippet}")
      return false if vector.nil?

      entry.issue_id = issue_id
      entry.project_id = project_id
      entry.title = title.to_s
      entry.snippet = snippet.to_s
      entry.source_updated_on = updated_on.to_s
      entry.values = vector
      entry.save!
      # The local row is the source of truth; the external store is a mirror, so
      # a failing Qdrant never loses an entry.
      vector_store.mirror(entry, vector)
      true
    end

    def embed(text)
      return nil if text.to_s.strip.length < 3

      @client.embed(text, :model => model)
    rescue StandardError => e
      Rails.logger.warn("redmine_sensei: embedding failed: #{e.class}: #{e.message}")
      nil
    end

    def snippet(text)
      flat = text.to_s.split("\n").map(&:strip).reject(&:empty?).join(' ')
      flat.length > 500 ? flat[0, 500] : flat
    end

    def wiki_enabled?(project)
      project.module_enabled?(:wiki) && project.wiki.present?
    end

    def model
      @settings['embedding_model'].to_s.strip
    end
  end
end
