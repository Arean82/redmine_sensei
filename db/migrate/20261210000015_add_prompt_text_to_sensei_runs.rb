# frozen_string_literal: true

# The exact prompt is what an auditor asks for first: "what did you send, and to
# whom". Storing it is opt-in, because it is also the largest and most sensitive
# column in the plugin — it carries issue text verbatim. Prune deletes it with the
# run it belongs to.
class AddPromptTextToSenseiRuns < ActiveRecord::Migration[6.1]
  def change
    add_column :sensei_runs, :prompt_text, :text
  end
end
