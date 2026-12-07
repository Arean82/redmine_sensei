# frozen_string_literal: true

# The model reports a 0..1 confidence per proposed field. It is stored twice:
# as JSON for the detail view, and as the row's minimum on an integer column so
# the queue can be ordered by it in SQL rather than in Ruby after pagination.
class AddConfidenceToSenseiProposals < ActiveRecord::Migration[7.2]
  def change
    add_column :sensei_proposals, :confidence_payload, :text
    add_column :sensei_proposals, :min_confidence, :integer
    add_index :sensei_proposals, :min_confidence
  end
end
