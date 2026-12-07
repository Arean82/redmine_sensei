# frozen_string_literal: true

# One row per user and day, so an administrator can see what the assistant costs
# per person. Chat spend follows people, not rules, so the existing per-rule
# budget cannot answer that question.
class CreateSenseiUsages < ActiveRecord::Migration[7.2]
  def change
    create_table :sensei_usages do |t|
      t.integer :user_id, :null => false
      t.date :day, :null => false
      t.integer :calls, :null => false, :default => 0
      t.integer :prompt_tokens, :null => false, :default => 0
      t.integer :completion_tokens, :null => false, :default => 0
      t.timestamps :null => false
    end
    add_index :sensei_usages, [:user_id, :day], :unique => true
  end
end
