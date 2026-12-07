# frozen_string_literal: true

# Which skills a project allows. A skill is registered globally, but an
# administrator decides per project whether it may be used there; no row means
# "not enabled", so a new skill never silently appears inside every project.
class CreateSenseiSkillProjects < ActiveRecord::Migration[7.2]
  def change
    create_table :sensei_skill_projects do |t|
      t.integer :project_id, :null => false
      t.string :skill_key, :null => false
      t.timestamps :null => false
    end
    add_index :sensei_skill_projects, [:project_id, :skill_key], :unique => true
  end
end
