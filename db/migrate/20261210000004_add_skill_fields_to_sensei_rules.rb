# frozen_string_literal: true

# A rule stops being only "edit these issue fields": it gains a kind, the skill it
# is bound to, the tools that skill may call, and the inputs an on-demand run
# supplies. Every column is nullable or defaulted, so a rule created before this
# migration keeps working as a plain field edit.
class AddSkillFieldsToSenseiRules < ActiveRecord::Migration[7.2]
  def change
    add_column :sensei_rules, :kind, :string, :null => false, :default => 'field_edit'
    add_column :sensei_rules, :skill_key, :string
    add_column :sensei_rules, :version, :integer, :null => false, :default => 1
    add_column :sensei_rules, :tools_payload, :text
    add_column :sensei_rules, :inputs_payload, :text
    add_index :sensei_rules, :skill_key
  end
end
