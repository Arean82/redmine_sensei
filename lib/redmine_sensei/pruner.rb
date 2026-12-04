# frozen_string_literal: true

module RedmineSensei
  # Keeps the tables from growing without bound.
  #
  # Runs are diagnostics and expire. Proposals that were never applied (rejected,
  # stale) also expire, together with their audit rows. Proposals that reached an
  # issue are never deleted: they are the record of what changed and how to undo
  # it, so they outlive any retention setting.
  class Pruner
    Result = Struct.new(:runs, :proposals, :audit_entries, keyword_init: true)

    EXPIRABLE_PROPOSAL_STATUSES = %w[rejected stale].freeze

    def initialize(days: RedmineSensei.retention_days, now: Time.current)
      @days = days
      @now = now
    end

    def call
      cutoff = @now - @days.days
      expired_ids = SenseiProposal.where(:status => EXPIRABLE_PROPOSAL_STATUSES)
                                  .where('created_at < ?', cutoff)
                                  .pluck(:id)

      audit_entries = expired_ids.empty? ? 0 : SenseiAuditEntry.where(:proposal_id => expired_ids).delete_all
      proposals = expired_ids.empty? ? 0 : SenseiProposal.where(:id => expired_ids).delete_all
      runs = SenseiRun.where('created_at < ?', cutoff).delete_all

      Rails.logger.info(
        "redmine_sensei: pruned #{runs} runs, #{proposals} proposals, #{audit_entries} audit entries " \
        "older than #{@days} days"
      )
      Result.new(:runs => runs, :proposals => proposals, :audit_entries => audit_entries)
    end
  end
end
