# frozen_string_literal: true

class SenseiProposal < ActiveRecord::Base
  STATUSES = %w[pending applied rejected reverted stale].freeze

  # Why a reviewer rejected a proposal. Aggregated per rule, this is what tells
  # an administrator whether the instruction or the model is at fault.
  REJECTION_REASONS = %w[wrong_value bad_wording hallucinated not_needed other].freeze

  belongs_to :rule, :class_name => 'SenseiRule', :optional => true
  belongs_to :issue
  belongs_to :project
  belongs_to :reviewed_by, :class_name => 'User', :optional => true
  belongs_to :applied_by, :class_name => 'User', :optional => true
  belongs_to :reverted_by, :class_name => 'User', :optional => true

  validates :status, :inclusion => { :in => STATUSES }
  validates :rejection_reason, :inclusion => { :in => REJECTION_REASONS }, :allow_nil => true

  scope :rejected_since, ->(time) { where(:status => 'rejected').where('created_at >= ?', time) }

  # Counts per reason, with the nil bucket named so the view has one shape.
  def self.rejection_reason_counts(since: 30.days.ago)
    counts = rejected_since(since).group(:rejection_reason).count
    counts.transform_keys { |key| key.presence || 'unspecified' }
  end

  scope :pending, -> { where(:status => 'pending') }
  scope :newest_first, -> { order(:created_at => :desc) }
  scope :for_project, ->(project) { where(:project_id => project.id) }

  # Percent per field, 0..100. Missing means the model did not say, which is
  # different from "unsure": the queue shows a dash rather than a zero.
  def confidence
    return {} if confidence_payload.blank?

    parsed = JSON.parse(confidence_payload)
    parsed.is_a?(Hash) ? parsed : {}
  rescue JSON::ParserError
    {}
  end

  def confidence=(value)
    self[:confidence_payload] = value.to_json
  end

  def confidence_for(field)
    value = confidence[field.to_s]
    value.nil? ? nil : value.to_i
  end

  # Candidate duplicates found by embedding similarity: [{issue_id, score}].
  # Sensei shows them, it never creates a Redmine relation by itself.
  def similar
    return [] if similar_payload.blank?

    parsed = JSON.parse(similar_payload)
    parsed.is_a?(Array) ? parsed : []
  rescue JSON::ParserError
    []
  end

  def similar=(value)
    self[:similar_payload] = value.to_a.to_json
  end

  def pending?
    status == 'pending'
  end

  def applied?
    status == 'applied'
  end

  def reverted?
    status == 'reverted'
  end

  def changes
    read_json(:changes_payload)
  end

  def changes=(value)
    self[:changes_payload] = value.to_json
  end

  def baseline
    read_json(:baseline_payload)
  end

  def baseline=(value)
    self[:baseline_payload] = value.to_json
  end

  def applied_changes
    read_json(:applied_payload)
  end

  def applied_changes=(value)
    self[:applied_payload] = value.to_json
  end

  def touch_stale!
    update!(:status => 'stale')
  end

  private

  def read_json(column)
    value = self[column]
    return {} if value.blank?

    parsed = JSON.parse(value)
    parsed.is_a?(Hash) ? parsed : {}
  rescue JSON::ParserError
    {}
  end
end
