# frozen_string_literal: true

# Dynamic client registration and the client-credentials grant for the MCP
# endpoint. Secrets are stored hashed: the plaintext is shown once, at
# registration, and never again.
class CreateSenseiMcpOauth < ActiveRecord::Migration[6.1]
  def change
    create_table :sensei_mcp_clients do |t|
      t.string :client_id, :null => false
      t.string :secret_hash, :null => false
      t.string :name
      t.datetime :created_at
    end
    add_index :sensei_mcp_clients, :client_id, :unique => true

    create_table :sensei_mcp_access_tokens do |t|
      t.string :token_hash, :null => false
      t.string :client_id, :null => false
      t.datetime :expires_at, :null => false
      t.datetime :created_at
    end
    add_index :sensei_mcp_access_tokens, :token_hash, :unique => true
  end
end
