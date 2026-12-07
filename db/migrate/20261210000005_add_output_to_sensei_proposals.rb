# frozen_string_literal: true

# `changes_payload` is a map of issue field to value, which cannot express a note,
# a report or a classification with no field to write. A proposal now declares what
# kind of output it carries; field edits keep the default so nothing that reads
# changes_payload has to change.
class AddOutputToSenseiProposals < ActiveRecord::Migration[7.2]
  def change
    add_column :sensei_proposals, :output_kind, :string, :null => false, :default => 'field_edit'
    add_column :sensei_proposals, :output_payload, :text
  end
end
