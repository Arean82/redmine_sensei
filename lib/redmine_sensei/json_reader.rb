# frozen_string_literal: true

require 'json'

module RedmineSensei
  # Pulls the first JSON object out of a model reply. Models wrap JSON in prose
  # or in a Markdown fence often enough that taking the raw body as JSON is not
  # reliable. Implemented with index/rindex only: no regular expressions.
  module JsonReader
    module_function

    def extract_object(text)
      return nil unless text.is_a?(String)

      body = strip_code_fence(text.strip)
      start = body.index('{')
      finish = body.rindex('}')
      return nil if start.nil? || finish.nil? || finish < start

      parsed = JSON.parse(body[start..finish])
      parsed.is_a?(Hash) ? parsed : nil
    rescue JSON::ParserError
      nil
    end

    # Removes one leading ```/```json fence and its trailing ``` when present.
    # A reply that is not fenced is returned unchanged.
    def strip_code_fence(text)
      return text unless text.start_with?('```')

      first_break = text.index("\n")
      return '' if first_break.nil?

      inner = text[(first_break + 1)..].to_s
      trimmed = inner.rstrip
      return trimmed[0, trimmed.length - 3] if trimmed.end_with?('```')

      inner
    end
  end
end
