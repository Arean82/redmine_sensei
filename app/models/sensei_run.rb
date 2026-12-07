# frozen_string_literal: true

class SenseiRun < ActiveRecord::Base
  STATUSES = %w[running succeeded failed skipped].freeze

  belongs_to :rule, :class_name => 'SenseiRule', :optional => true
  belongs_to :issue, :optional => true

  validates :status, :inclusion => { :in => STATUSES }

  scope :newest_first, -> { order(:created_at => :desc) }

  def details
    return {} if details_payload.blank?

    parsed = JSON.parse(details_payload)
    parsed.is_a?(Hash) ? parsed : {}
  rescue JSON::ParserError
    {}
  end

  def details=(value)
    self[:details_payload] = value.to_json
  end

  # Rows for the runs page: one per field the policy dropped or complained about.
  def decision_rows
    rows = []
    Array(details['skipped']).each do |field, info|
      rows << [field.to_s, 'dropped', info.is_a?(Hash) ? info['message'].to_s : info.to_s]
    end
    Array(details['errors']).each do |error|
      next unless error.is_a?(Hash)

      rows << [error['field'].to_s, 'refused', error['message'].to_s]
    end
    rows.uniq
  end
end
