# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# The external vector store is a mirror plus a search backend; the local row stays
# the source of truth, so a broken Qdrant degrades the search instead of losing
# data.
class SenseiVectorStoresTest < ActiveSupport::TestCase
  def settings(overrides = {})
    { 'vector_store' => 'qdrant', 'qdrant_url' => 'https://qdrant.example.com',
      'qdrant_collection' => 'sensei', 'qdrant_api_key' => '' }.merge(overrides)
  end

  def ok(body = '{}')
    response = Net::HTTPOK.new('1.1', '200', 'OK')
    response.instance_variable_set(:@body, body)
    response.instance_variable_set(:@read, true)
    response
  end

  def missing
    Net::HTTPNotFound.new('1.1', '404', 'Not Found').tap do |response|
      response.instance_variable_set(:@body, '{}')
      response.instance_variable_set(:@read, true)
    end
  end

  def test_internal_is_the_default
    assert_equal 'internal', RedmineSensei::VectorStores.for({}).name
  end

  def test_qdrant_is_selected_by_the_setting
    assert_equal 'qdrant', RedmineSensei::VectorStores.for(settings).name
  end

  def test_a_missing_collection_is_created
    store = RedmineSensei::VectorStores.for(settings)
    store.expects(:request).with(:get, '/collections/sensei').returns(missing)
    store.expects(:request).with(:put, '/collections/sensei', :vectors => { :size => 3, :distance => 'Cosine' })
         .returns(ok)

    store.send(:ensure_collection, 3)
  end

  def test_an_entry_is_mirrored_with_its_local_id
    store = RedmineSensei::VectorStores.for(settings)
    entry = SenseiIndexEntry.new(:id => 7, :kind => 'issue', :record_id => 3, :issue_id => 3,
                                 :project_id => 1, :title => 'T', :snippet => 'S')
    store.stubs(:ensure_collection).returns(true)
    captured = nil
    store.stubs(:request).with do |method, path, body|
      captured = [method, path, body]
      true
    end.returns(ok)

    assert store.mirror(entry, [0.1, 0.2, 0.3])
    assert_equal 7, captured[2][:points].first[:id]
    assert_equal 'issue', captured[2][:points].first[:payload][:kind]
  end

  def test_a_search_returns_payloads
    store = RedmineSensei::VectorStores.for(settings)
    store.stubs(:request).returns(ok({ 'result' => [{ 'payload' => { 'kind' => 'issue', 'issue_id' => 3 } }] }.to_json))

    payloads = store.search([0.1, 0.2], 5)

    assert_equal [3], payloads.map { |payload| payload['issue_id'] }
  end

  def test_a_failing_store_answers_nil_so_the_caller_falls_back
    store = RedmineSensei::VectorStores.for(settings)
    store.stubs(:request).returns(Net::HTTPInternalServerError.new('1.1', '500', 'boom'))

    assert_nil store.search([0.1], 5)
  end

  def test_an_unconfigured_store_is_inert
    store = RedmineSensei::VectorStores.for(settings('qdrant_url' => ''))

    refute store.configured?
    assert_nil store.search([0.1], 5)
    refute store.mirror(SenseiIndexEntry.new(:id => 1), [0.1])
  end

  def test_the_retriever_uses_the_payload_path_when_the_store_answers
    store = mock
    store.stubs(:search).returns([{ 'kind' => 'issue', 'issue_id' => 3, 'record_id' => 3,
                                    'title' => 'T', 'snippet' => 'S' }])
    client = mock
    client.stubs(:embed).returns([0.1, 0.2])
    retriever = RedmineSensei::Retriever.new(settings, :client => client, :vector_store => store)
    retriever.stubs(:available?).returns(true)

    hits = retriever.search('anything', :identity => User.find(1))

    assert_equal [3], hits.map(&:issue_id)
  end
end
