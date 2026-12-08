# frozen_string_literal: true

# A ceiling for one project, between the plugin-wide budget and the per-rule one.
# A project manager can stop one project's spend without touching anyone else's,
# and without the administrator editing every rule in it.
#
# sensei_runs gets its own project_id in the same migration: the budget is counted
# from that column, and counting through the issue would miss a project-target run,
# which has no issue at all.
class CreateSenseiProjectBudgets < ActiveRecord::Migration[6.1]
  def change
    create_table :sensei_project_budgets do |t|
      t.integer :project_id, null: false
      t.integer :daily_call_limit, null: false, default: 0
      t.integer :daily_token_limit, null: false, default: 0
      t.timestamps
    end

    add_index :sensei_project_budgets, :project_id, :unique => true

    add_column :sensei_runs, :project_id, :integer
    add_index :sensei_runs, :project_id
  end
end
