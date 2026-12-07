# frozen_string_literal: true

# One conversation per user per project, and its messages. Kept in the plugin's
# own tables: a chat is not an issue journal, and mixing them would put model
# output into the audit trail of an issue that nobody approved.
class CreateSenseiChats < ActiveRecord::Migration[7.2]
  def change
    create_table :sensei_chats do |t|
      t.integer :project_id, :null => false
      t.integer :user_id, :null => false
      t.string :title
      t.timestamps :null => false
    end
    add_index :sensei_chats, [:project_id, :user_id]

    create_table :sensei_chat_messages do |t|
      t.integer :chat_id, :null => false
      t.string :role, :null => false
      t.text :content
      t.text :citations_payload
      t.integer :proposal_id
      t.timestamps :null => false
    end
    add_index :sensei_chat_messages, [:chat_id, :id]
  end
end
