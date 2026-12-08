# frozen_string_literal: true

# A rule, and the proposal it produces, now declare what they write to. Defaulted
# to 'issue', so every existing row keeps meaning exactly what it meant before and
# nothing that reads changes_payload has to change.
class AddTargetTypeToSenseiRulesAndProposals < ActiveRecord::Migration[7.2]
  def change
    add_column :sensei_rules, :target_type, :string, :null => false, :default => 'issue'
    add_column :sensei_proposals, :target_type, :string, :null => false, :default => 'issue'
    add_index :sensei_proposals, :target_type
  end
end
