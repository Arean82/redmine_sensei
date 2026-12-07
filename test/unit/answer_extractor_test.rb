# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiAnswerExtractorTest < ActiveSupport::TestCase
  def extract(chunks)
    visible = +''
    extractor = RedmineSensei::AnswerExtractor.new { |text| visible << text }
    Array(chunks).each { |chunk| extractor.feed(chunk) }
    visible
  end

  def test_it_emits_only_the_answer_text
    json = '{"answer": "Issue #1 is blocked by #4.", "proposal": {"changes": {}}}'

    assert_equal 'Issue #1 is blocked by #4.', extract(json)
  end

  def test_it_finds_the_answer_after_another_key
    json = '{"rationale":"because","answer":"second key"}'

    assert_equal 'second key', extract(json)
  end

  def test_it_works_when_the_answer_is_the_first_key_without_spaces
    assert_equal 'tight', extract('{"answer":"tight"}')
  end

  def test_it_decodes_escapes
    json = '{"answer":"He said \\"hi\\"\\nthen left"}'

    assert_equal "He said \"hi\"\nthen left", extract(json)
  end

  def test_it_decodes_a_unicode_escape
    assert_equal 'café', extract('{"answer":"caf\\u00e9"}')
  end

  def test_it_stops_at_the_closing_quote
    json = '{"answer":"done"} trailing "noise"'

    assert_equal 'done', extract(json)
  end

  def test_it_survives_a_key_split_across_chunks
    assert_equal 'split', extract(['{"ans', 'wer": "split"}'])
  end

  def test_it_emits_the_same_text_whatever_the_chunk_boundaries
    json = '{"answer":"a \\"b\\" c\\u00e9 d"}'
    whole = extract(json)
    char_by_char = extract(json.each_char.to_a)

    assert_equal whole, char_by_char
    assert_equal 'a "b" cé d', whole
  end

  def test_a_fenced_reply_is_still_read
    assert_equal 'fenced', extract("```json\n{\"answer\":\"fenced\"}\n```")
  end

  # A non-string value has nothing worth previewing; the finished body is parsed
  # by JsonReader anyway.
  def test_a_null_answer_emits_nothing
    assert_equal '', extract('{"answer": null, "other": "x"}')
  end

  def test_a_reply_without_the_key_emits_nothing
    assert_equal '', extract('{"rationale":"no answer here"}')
  end
end
