# frozen_string_literal: true

# One row per issue and embedding model. The vector is stored as JSON text so no
# pgvector extension is required: similarity is computed in Ruby over a small
# candidate set, which is enough for "is this a duplicate" and for retrieval.
class CreateSenseiEmbeddings < ActiveRecord::Migration[7.2]
  def change
    create_table :sensei_embeddings do |t|
      t.integer :issue_id, :null => false
      t.string :model, :null => false
      t.string :source_updated_on
      t.text :vector
      t.integer :dimensions
      t.timestamps :null => false
    end
    add_index :sensei_embeddings, [:issue_id, :model], :unique => true
  end
end
