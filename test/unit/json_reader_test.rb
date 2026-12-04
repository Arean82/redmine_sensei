# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

class SenseiJsonReaderTest < ActiveSupport::TestCase
  def test_extracts_plain_object
    assert_equal({ 'a' => 1 }, RedmineSensei::JsonReader.extract_object('{"a": 1}'))
  end

  def test_extracts_object_from_prose
    text = 'Sure, here it is: {"a": 1} hope that helps'
    assert_equal({ 'a' => 1 }, RedmineSensei::JsonReader.extract_object(text))
  end

  def test_extracts_object_from_json_fence
    text = "```json\n{\"a\": 1}\n```"
    assert_equal({ 'a' => 1 }, RedmineSensei::JsonReader.extract_object(text))
  end

  def test_extracts_object_from_bare_fence
    text = "```\n{\"a\": 1}\n```"
    assert_equal({ 'a' => 1 }, RedmineSensei::JsonReader.extract_object(text))
  end

  def test_returns_nil_for_invalid_json
    assert_nil RedmineSensei::JsonReader.extract_object('{not json}')
  end

  def test_returns_nil_for_array
    assert_nil RedmineSensei::JsonReader.extract_object('[1, 2]')
  end

  def test_returns_nil_for_nil
    assert_nil RedmineSensei::JsonReader.extract_object(nil)
  end

  def test_returns_nil_for_text_without_object
    assert_nil RedmineSensei::JsonReader.extract_object('no object here')
  end
end
