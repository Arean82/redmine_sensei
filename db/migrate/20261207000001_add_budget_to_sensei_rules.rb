# frozen_string_literal: true

# Per-rule budgets. 0 means "no limit of its own": the plugin-wide setting
# applies, and 0 there means unlimited.
class AddBudgetToSenseiRules < ActiveRecord::Migration[6.1]
  def change
    add_column :sensei_rules, :daily_call_limit, :integer, :null => false, :default => 0
    add_column :sensei_rules, :daily_token_limit, :integer, :null => false, :default => 0
  end
end
