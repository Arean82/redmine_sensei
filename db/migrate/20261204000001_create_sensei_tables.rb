# frozen_string_literal: true

class CreateSenseiTables < ActiveRecord::Migration[6.1]
  def change
    create_table :sensei_rules do |t|
      t.string :name, null: false
      t.integer :project_id, index: true
      t.string :trigger_event, null: false, default: 'issue_created'
      t.text :instruction
      t.text :allowed_fields
      t.boolean :enabled, null: false, default: true
      t.boolean :auto_apply, null: false, default: false
      t.integer :author_id
      t.timestamps null: false
    end

    create_table :sensei_proposals do |t|
      t.integer :rule_id, index: true
      t.integer :issue_id, null: false, index: true
      t.integer :project_id, null: false, index: true
      t.string :status, null: false, default: 'pending', index: true
      t.text :changes_payload
      t.text :baseline_payload
      t.text :applied_payload
      t.text :rationale
      t.string :model
      t.integer :prompt_tokens
      t.integer :completion_tokens
      t.integer :reviewed_by_id
      t.integer :applied_by_id
      t.integer :reverted_by_id
      t.datetime :applied_on
      t.datetime :reverted_on
      t.timestamps null: false
    end

    # The issue page asks for the pending proposals of one issue on every view.
    add_index :sensei_proposals, [:issue_id, :status]

    create_table :sensei_runs do |t|
      t.integer :rule_id, index: true
      t.integer :issue_id, index: true
      t.datetime :created_at, null: false, index: true
      t.string :status, null: false, default: 'running'
      t.string :model
      t.integer :prompt_tokens
      t.integer :completion_tokens
      t.integer :latency_ms
      t.text :error_message
    end

    create_table :sensei_audit_entries do |t|
      t.integer :proposal_id, index: true
      t.integer :user_id
      t.string :action, null: false
      t.text :details_payload
      t.datetime :created_at, null: false
    end
  end
end
