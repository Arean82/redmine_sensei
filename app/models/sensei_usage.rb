# frozen_string_literal: true

# Daily counters per user. Incremented after a call succeeds or fails, because a
# failed call still cost a request.
class SenseiUsage < ActiveRecord::Base
  validates :user_id, :day, :presence => true

  class << self
    def record(user, prompt_tokens: 0, completion_tokens: 0, day: Date.current)
      return nil if user.nil?

      row = find_or_initialize_by(:user_id => user.id, :day => day)
      row.calls = row.calls.to_i + 1
      row.prompt_tokens = row.prompt_tokens.to_i + prompt_tokens.to_i
      row.completion_tokens = row.completion_tokens.to_i + completion_tokens.to_i
      row.save!
      row
    rescue StandardError => e
      # Accounting must never break the thing it is accounting for.
      Rails.logger.warn("redmine_sensei: could not record usage: #{e.class}: #{e.message}")
      nil
    end

    def today(user)
      find_by(:user_id => user.id, :day => Date.current)
    end

    # A per-user ceiling, separate from the plugin-wide budget: chat spend
    # follows people. 0 means no per-user ceiling.
    def over_quota?(user)
      limit = RedmineSensei.user_daily_call_limit
      return false unless limit.positive?

      row = today(user)
      row.present? && row.calls.to_i >= limit
    end
  end
end
