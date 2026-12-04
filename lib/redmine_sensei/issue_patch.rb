# frozen_string_literal: true

module RedmineSensei
  module IssuePatch
    extend ActiveSupport::Concern

    included do
      after_create_commit do
        RedmineSensei::Dispatcher.issue_saved(self, :created)
      end

      after_update_commit do
        RedmineSensei::Dispatcher.issue_saved(self, :updated)
      end
    end
  end
end
