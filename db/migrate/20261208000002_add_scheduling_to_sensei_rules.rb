# frozen_string_literal: true

# A rule whose trigger is "scheduled" is swept on issues that have not moved in
# stale_days, at most once per cooldown_days per issue.
class AddSchedulingToSenseiRules < ActiveRecord::Migration[6.1]
  def change
    add_column :sensei_rules, :stale_days, :integer, :null => false, :default => 7
    add_column :sensei_rules, :cooldown_days, :integer, :null => false, :default => 7
  end
end
