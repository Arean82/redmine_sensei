# frozen_string_literal: true

require 'tempfile'
require File.expand_path('../../test_helper', __FILE__)

class SenseiRetrieverTest < ActiveSupport::TestCase
  # Deterministic embeddings: the vector encodes which words are present, so a
  # query sharing words with an entry scores higher. No provider is called.
  class FakeClient
    VOCAB = %w[recipe print broken login search].freeze

    attr_reader :calls

    def initialize
      @calls = []
    end

    def embed(text, model:)
      @calls << [text, model]
      lowered = text.to_s.downcase
      VOCAB.map { |word| lowered.include?(word) ? 1.0 : 0.0 } + [0.1]
    end
  end

  def setup
    @settings = { 'endpoint' => 'https://api.example.com/v1', 'api_key' => 'k',
                  'embedding_model' => 'embed-test' }
    @client = FakeClient.new
    @project = Project.find(1)
    SenseiIndexEntry.delete_all
  end

  def teardown
    SenseiIndexEntry.delete_all
  end

  def retriever
    RedmineSensei::Retriever.new(@settings, :client => @client)
  end

  # Attachment bodies are indexed only for formats Redmine reads without a gem.
  # A binary is skipped rather than sent as bytes, so it cannot poison the index.
  def attach(issue, filename, content)
    file = Tempfile.new(['sensei', File.extname(filename)])
    file.binmode
    file.write(content)
    file.rewind

    attachment = Attachment.new(:container => issue, :author => User.find(1),
                                :filename => filename,
                                :content_type => 'text/plain',
                                :filesize => content.bytesize)
    attachment.file = file
    attachment.save!
    attachment
  ensure
    file&.close!
  end

  def test_a_text_attachment_is_indexed
    attach(Issue.find(1), 'notes.txt', 'gift card checkout fails on staging')

    counts = retriever.index!(:project => @project, :identity => User.find(1))

    assert_operator counts[:attachment], :>, 0
    assert SenseiIndexEntry.of_kind('attachment').count.positive?
  end

  def test_a_binary_attachment_is_not_indexed
    attach(Issue.find(1), 'report.pdf', "\x00\x01binary\x02")

    retriever.index!(:project => @project, :identity => User.find(1))

    assert_equal 0, SenseiIndexEntry.of_kind('attachment').count
  end

  def test_indexes_issues_for_a_project
    counts = retriever.index!(:project => @project, :identity => User.find(1))

    assert_operator counts[:issue], :>, 0
    assert SenseiIndexEntry.of_kind('issue').count.positive?
    assert_equal 'embed-test', SenseiIndexEntry.first.model
  end

  def test_indexing_twice_does_not_duplicate_rows
    retriever.index!(:project => @project, :identity => User.find(1))
    before = SenseiIndexEntry.count
    retriever.index!(:project => @project, :identity => User.find(1))

    assert_equal before, SenseiIndexEntry.count
  end

  def test_search_returns_the_closest_entry_first
    retriever.index!(:project => @project, :identity => User.find(1))

    hits = retriever.search('recipe print', :identity => User.find(1), :project => @project)
    assert hits.any?
    assert_operator hits.first.score, :>, 0.5
    scores = hits.map(&:score)
    assert_equal scores.sort.reverse, scores, 'hits must be ordered best first'
  end

  def test_search_respects_the_limit
    retriever.index!(:project => @project, :identity => User.find(1))

    hits = retriever.search('recipe', :identity => User.find(1), :project => @project, :limit => 2)
    assert_operator hits.length, :<=, 2
  end

  def test_a_short_query_returns_nothing
    assert_empty retriever.search('a', :identity => User.find(1), :project => @project)
  end

  def test_search_is_unavailable_without_an_embedding_model
    plain = RedmineSensei::Retriever.new({ 'endpoint' => 'https://x/v1' }, :client => @client)

    refute plain.available?
    assert_empty plain.search('recipe', :identity => User.find(1))
  end

  def test_an_entry_for_an_invisible_issue_is_never_returned
    # An issue in a private project: anonymous cannot see it, so the entry must be
    # filtered out before any similarity is computed.
    private_issue = Issue.where(:project_id => Project.where(:is_public => false).select(:id)).first
    skip 'no private issue in the fixtures' if private_issue.nil?
    refute Issue.visible(User.anonymous).where(:id => private_issue.id).exists?

    SenseiIndexEntry.create!(:kind => 'issue', :record_id => private_issue.id,
                             :issue_id => private_issue.id,
                             :project_id => private_issue.project_id,
                             :title => 'recipe secret', :model => 'embed-test',
                             :values => [1.0, 1, 1, 0, 0, 0.1])

    assert_empty retriever.search('recipe', :identity => User.anonymous)
  end

  def test_wiki_entries_are_returned_for_the_project
    SenseiIndexEntry.create!(:kind => 'wiki', :record_id => 999, :project_id => @project.id,
                             :title => 'Recipe notes', :model => 'embed-test',
                             :values => [1.0, 1, 1, 0, 0, 0.1])

    hits = retriever.search('recipe', :identity => User.find(1), :project => @project)

    assert_includes hits.map(&:kind), 'wiki'
  end
end
