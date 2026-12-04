# frozen_string_literal: true

# Append-only record of everything done to or on behalf of a proposal. Never
# updated in place: a reviewer must be able to reconstruct who did what.
class SenseiAuditEntry < ActiveRecord::Base
  belongs_to :proposal, :class_name => 'SenseiProposal', :optional => true
  belongs_to :user, :optional => true

  validates :action, :presence => true

  scope :newest_first, -> { order(:id => :desc) }

  def self.record(action, proposal: nil, user: nil, details: {})
    create!(
      :action => action.to_s,
      :proposal_id => proposal&.id,
      :user_id => user&.id,
      :details_payload => details.to_json
    )
  end

  def details
    return {} if details_payload.blank?

    parsed = JSON.parse(details_payload)
    parsed.is_a?(Hash) ? parsed : {}
  rescue JSON::ParserError
    {}
  end
end
