# frozen_string_literal: true

# Cached vector for one issue under one model. Cached on updated_on: an edited
# issue is re-embedded, an untouched one costs nothing.
class SenseiEmbedding < ActiveRecord::Base
  belongs_to :issue, :optional => true

  def vector_values
    return [] if vector.blank?

    parsed = JSON.parse(vector)
    parsed.is_a?(Array) ? parsed.map(&:to_f) : []
  rescue JSON::ParserError
    []
  end

  def vector_values=(values)
    self[:vector] = values.to_a.map(&:to_f).to_json
    self[:dimensions] = values.length
  end

  def self.stale_for?(issue, model)
    record = find_by(:issue_id => issue.id, :model => model)
    return true if record.nil?
    return true if record.vector_values.empty?

    record.source_updated_on.to_s != issue.updated_on.to_s
  end
end
