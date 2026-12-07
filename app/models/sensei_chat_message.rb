# frozen_string_literal: true

class SenseiChatMessage < ActiveRecord::Base
  ROLES = %w[user assistant].freeze

  belongs_to :chat, :class_name => 'SenseiChat', :optional => true

  validates :role, :presence => true, :inclusion => { :in => ROLES }

  def citations
    return [] if citations_payload.blank?

    parsed = JSON.parse(citations_payload)
    parsed.is_a?(Array) ? parsed : []
  rescue JSON::ParserError
    []
  end

  def citations=(value)
    self[:citations_payload] = Array(value).to_json
  end
end
