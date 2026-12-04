# frozen_string_literal: true

module RedmineSensei
  # The only code path that writes a proposal to an issue. It exists so that
  # every write goes through the same three gates: the issue must not have moved
  # since the proposal was made, Redmine's own safe_attributes filter must accept
  # every field (workflow and role rules included), and the result is recorded
  # with the values before and after.
  class Applier
    class Error < StandardError; end
    class StaleError < Error; end
    class ApplyError < Error; end

    attr_reader :proposal, :user, :note

    def initialize(proposal, user:, note: nil)
      @proposal = proposal
      @user = user
      @note = note
    end

    def apply!
      raise Error, 'only a pending proposal can be applied' unless proposal.pending?

      issue = load_issue
      ensure_editable(issue)
      changes = proposal.changes
      raise ApplyError, 'proposal has no changes' if changes.empty?

      assert_unchanged(issue, proposal.baseline.slice(*changes.keys), 'proposed')

      before = snapshot(issue, changes.keys)

      RedmineSensei.without_dispatch do
        as_user do
          issue.init_journal(user, note_for(issue))
          issue.safe_attributes = changes
          assert_accepted(issue, changes.keys)
          unless issue.save
            raise ApplyError, issue.errors.full_messages.join(', ')
          end
        end
      end

      after = snapshot(issue, changes.keys)
      proposal.update!(
        :status => 'applied',
        :applied_by_id => user.id,
        :applied_on => Time.current,
        :applied_payload => after.to_json
      )
      SenseiAuditEntry.record(:applied, :proposal => proposal, :user => user,
                                         :details => { :before => before, :after => after })
      Rails.logger.info(
        "redmine_sensei: proposal #{proposal.id} applied to issue #{issue.id} by #{user.login} " \
        "(#{after.keys.join(', ')})"
      )
      proposal
    end

    def revert!
      raise Error, 'only an applied proposal can be reverted' unless proposal.applied?

      issue = load_issue
      ensure_editable(issue)
      applied = proposal.applied_changes
      fields = applied.keys
      raise ApplyError, 'nothing recorded to revert' if fields.empty?

      assert_unchanged(issue, applied, 'applied')

      RedmineSensei.without_dispatch do
        as_user do
          issue.init_journal(user, revert_note)
          issue.safe_attributes = proposal.baseline.slice(*fields)
          assert_accepted(issue, fields)
          unless issue.save
            raise ApplyError, issue.errors.full_messages.join(', ')
          end
        end
      end

      proposal.update!(
        :status => 'reverted',
        :reverted_by_id => user.id,
        :reverted_on => Time.current
      )
      SenseiAuditEntry.record(:reverted, :proposal => proposal, :user => user,
                                          :details => { :restored => proposal.baseline.slice(*fields) })
      Rails.logger.info("redmine_sensei: proposal #{proposal.id} reverted on issue #{issue.id} by #{user.login}")
      proposal
    end

    private

    def load_issue
      issue = Issue.find_by(:id => proposal.issue_id)
      raise Error, "issue #{proposal.issue_id} no longer exists" if issue.nil?

      issue
    end

    def ensure_editable(issue)
      return if user.admin?
      return if issue.editable?(user)

      raise ApplyError, "#{user.login} is not allowed to edit issue ##{issue.id}"
    end

    # Fails when the issue changed since the snapshot. Applying over a field
    # somebody else has since edited would silently discard their work, so the
    # proposal is marked stale and has to be regenerated.
    def assert_unchanged(issue, expected, label)
      current = snapshot(issue, expected.keys)
      moved = expected.keys.select do |field|
        current[field].to_s != expected[field].to_s
      end
      return if moved.empty?

      proposal.touch_stale!
      SenseiAuditEntry.record(:stale, :proposal => proposal,
                                       :details => { :fields => moved, :checked => label })
      raise StaleError, "issue changed since the proposal was #{label}: #{moved.join(', ')}"
    end

    # safe_attributes silently drops fields the user may not set, which would
    # apply a partial change without telling anyone. Fail instead.
    def assert_accepted(issue, fields)
      dropped = fields.reject { |field| issue.attribute_changed?(field) }
      return if dropped.empty?

      raise ApplyError, "not permitted on this issue: #{dropped.join(', ')}"
    end

    # safe_attributes= reads User.current to decide which fields the writer may
    # set, so the approval must run as the reviewer, not as the job's anonymous
    # user. Restored afterwards because User.current is thread-local in Redmine.
    def as_user
      previous = User.current
      User.current = user
      yield
    ensure
      User.current = previous
    end

    def snapshot(issue, fields)
      fields.each_with_object({}) { |field, memo| memo[field] = issue.read_attribute(field) }
    end

    def note_for(issue)
      note.presence || I18n.t('sensei.journal.applied', :rule => proposal.rule&.name || '-')
    end

    def revert_note
      I18n.t('sensei.journal.reverted', :rule => proposal.rule&.name || '-')
    end
  end
end
