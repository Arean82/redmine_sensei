# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiEmbedderTest < ActiveSupport::TestCase
  def test_identical_vectors_score_one
    assert_in_delta 1.0, RedmineSensei::Embedder.cosine([1.0, 2.0, 3.0], [1.0, 2.0, 3.0]), 0.001
  end

  def test_orthogonal_vectors_score_zero
    assert_in_delta 0.0, RedmineSensei::Embedder.cosine([1.0, 0.0], [0.0, 1.0]), 0.001
  end

  def test_mismatched_dimensions_score_zero_instead_of_raising
    assert_in_delta 0.0, RedmineSensei::Embedder.cosine([1.0], [1.0, 2.0]), 0.001
  end

  def test_zero_vector_scores_zero
    assert_in_delta 0.0, RedmineSensei::Embedder.cosine([0.0, 0.0], [1.0, 1.0]), 0.001
  end

  def test_unavailable_without_an_embedding_model
    embedder = RedmineSensei::Embedder.new({ 'endpoint' => 'https://x/v1', 'api_key' => 'k' })

    refute embedder.available?
  end

  def test_threshold_is_read_from_the_settings_and_clamped
    assert_in_delta 0.65, RedmineSensei.similarity_threshold('similarity_threshold' => '0.65'), 0.001
    assert_in_delta 1.0, RedmineSensei.similarity_threshold('similarity_threshold' => '5'), 0.001
    assert_in_delta 0.8, RedmineSensei.similarity_threshold('similarity_threshold' => 'nonsense'), 0.001
  end
end
