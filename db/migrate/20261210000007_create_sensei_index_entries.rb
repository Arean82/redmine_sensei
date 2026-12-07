# frozen_string_literal: true

# One row per indexed record: an issue, a comment, or a wiki page. The vector is
# JSON text so no database extension is required; the project and issue ids are
# stored so a query can be filtered before any similarity is computed.
class CreateSenseiIndexEntries < ActiveRecord::Migration[7.2]
  def change
    create_table :sensei_index_entries do |t|
      t.string :kind, :null => false
      t.integer :record_id, :null => false
      t.integer :issue_id
      t.integer :project_id
      t.string :title
      t.text :snippet
      t.string :model, :null => false
      t.string :source_updated_on
      t.text :vector
      t.integer :dimensions
      t.timestamps :null => false
    end
    add_index :sensei_index_entries, [:kind, :record_id, :model], :unique => true,
              :name => 'index_sensei_index_entries_unique'
    add_index :sensei_index_entries, [:project_id, :kind]
  end
end
