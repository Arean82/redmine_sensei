# frozen_string_literal: true

# A skill defined in the database: an instruction, the tools it may call and a
# few examples, editable by an administrator without a deploy. Code-registered
# skills never touch this table; the registry merges both into one list.
class CreateSenseiSkills < ActiveRecord::Migration[7.2]
  def change
    create_table :sensei_skills do |t|
      t.string :key, :null => false
      t.string :label, :null => false
      t.text :description
      t.string :kind, :null => false, :default => 'field_edit'
      t.text :instruction
      t.text :tools_payload
      t.text :examples_payload
      t.boolean :read_only, :null => false, :default => true
      t.boolean :enabled, :null => false, :default => true
      t.timestamps :null => false
    end
    add_index :sensei_skills, :key, :unique => true
  end
end
