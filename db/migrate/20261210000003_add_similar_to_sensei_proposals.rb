# frozen_string_literal: true

# Candidate duplicates found by embedding similarity. Stored rather than acted
# on: Sensei never creates a "duplicates" relation by itself, it shows the
# reviewer the candidates and their score.
class AddSimilarToSenseiProposals < ActiveRecord::Migration[7.2]
  def change
    add_column :sensei_proposals, :similar_payload, :text
  end
end
