# frozen_string_literal: true

class CreateSenseiMcpServers < ActiveRecord::Migration[6.1]
  def change
    create_table :sensei_mcp_servers do |t|
      t.string :name, :null => false
      t.string :url
      t.string :transport, :null => false, :default => 'http'
      t.string :command
      t.text :arguments
      t.text :token
      t.string :prefix, :null => false, :default => 'mcp__'
      t.integer :cache_minutes, :null => false, :default => 10
      t.integer :timeout, :null => false, :default => 5
      t.boolean :read_only, :null => false, :default => true
      t.boolean :enabled, :null => false, :default => true
      t.text :instructions
      t.timestamps
    end

    add_index :sensei_mcp_servers, :name, :unique => true
  end
end
