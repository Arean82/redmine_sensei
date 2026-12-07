# frozen_string_literal: true

# Per-field outcome of an analysis: which proposed field was dropped and why.
# Kept beside error_message, which stays the one-line summary.
class AddDetailsToSenseiRuns < ActiveRecord::Migration[6.1]
  def change
    add_column :sensei_runs, :details_payload, :text
  end
end
