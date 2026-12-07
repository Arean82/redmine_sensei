# frozen_string_literal: true

# A fixed reason beside the free-text note, so rejections can be aggregated into
# something useful for tuning a rule.
class AddRejectionReasonToSenseiProposals < ActiveRecord::Migration[6.1]
  def change
    add_column :sensei_proposals, :rejection_reason, :string, :limit => 32
  end
end
