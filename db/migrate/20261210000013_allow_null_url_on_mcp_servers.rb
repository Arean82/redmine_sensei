# frozen_string_literal: true

# A stdio server has a command, not a URL, so the column cannot be NOT NULL.
class AllowNullUrlOnMcpServers < ActiveRecord::Migration[6.1]
  def change
    change_column_null :sensei_mcp_servers, :url, true
  end
end
