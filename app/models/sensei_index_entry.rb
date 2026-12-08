# frozen_string_literal: true

# One indexed record. Kept deliberately separate from sensei_embeddings, which
# caches issue vectors for duplicate detection: this table spans content types
# and carries the title and snippet a search result needs to be readable.
class SenseiIndexEntry < ActiveRecord::Base
  KINDS = %w[issue comment wiki attachment].freeze

  validates :kind, :presence => true, :inclusion => { :in => KINDS }
  validates :record_id, :presence => true

  scope :of_kind, ->(kind) { where(:kind => kind.to_s) }
  scope :for_project, ->(project_id) { where(:project_id => project_id) }

  def self.vectors(model)
    where(:model => model).pluck(:id, :vector)
  end

  def values
    return [] if vector.blank?

    parsed = JSON.parse(vector)
    parsed.is_a?(Array) ? parsed.map(&:to_f) : []
  rescue JSON::ParserError
    []
  end

  def values=(list)
    self[:vector] = list.to_a.map(&:to_f).to_json
    self[:dimensions] = list.length
  end
end
