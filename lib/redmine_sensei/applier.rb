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
    class DryRunError < Error; end

    attr_reader :proposal, :user, :note

    def initialize(proposal, user:, note: nil)
      @proposal = proposal
      @user = user
      @note = note
    end

    def apply!
      # Dry run means "nothing is written automatically", and an approval is a
      # human click, not an automatic write — but the setting is called dry run,
      # so it must hold for this path too. Revert stays available: it only undoes
      # a write that dry run would have prevented anyway.
      if RedmineSensei.dry_run?
        raise DryRunError, 'dry run is enabled: nothing is written to an issue'
      end
      raise Error, 'only a pending proposal can be applied' unless proposal.pending?
      return apply_to_project! if proposal.project_target?

      issue = load_issue
      ensure_editable(issue)
      changes = proposal.changes
      raise ApplyError, 'proposal has no changes' if changes.empty?

      assert_unchanged(issue, proposal.baseline.slice(*changes.keys), 'proposed')

      before = snapshot(issue, changes.keys)

      RedmineSensei.without_dispatch do
        as_user do
          issue.init_journal(user, note_for(issue))
          issue.safe_attributes = attributes_for(issue, changes)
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
      return revert_project! if proposal.project_target?

      issue = load_issue
      ensure_editable(issue)
      applied = proposal.applied_changes
      fields = applied.keys
      raise ApplyError, 'nothing recorded to revert' if fields.empty?

      assert_unchanged(issue, applied, 'applied')

      RedmineSensei.without_dispatch do
        as_user do
          issue.init_journal(user, revert_note)
          issue.safe_attributes = attributes_for(issue, proposal.baseline.slice(*fields))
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

    def load_project
      project = Project.find_by(:id => proposal.project_id)
      raise Error, "project #{proposal.project_id} no longer exists" if project.nil?

      project
    end

    # A project has no journal, so the note is not written anywhere: the audit
    # entry is the record of the change, exactly as it is for an issue.
    def apply_to_project!
      project = load_project
      ensure_project_editable(project)
      changes = proposal.changes
      raise ApplyError, 'proposal has no changes' if changes.empty?

      assert_project_unchanged(project, proposal.baseline.slice(*changes.keys), 'proposed')
      before = project_snapshot(project, changes.keys)

      RedmineSensei.without_dispatch do
        as_user do
          project.safe_attributes = project_attributes_for(changes)
          assert_project_accepted(project, changes.keys)
          raise ApplyError, project.errors.full_messages.join(', ') unless project.save
        end
      end

      after = project_snapshot(project, changes.keys)
      proposal.update!(
        :status => 'applied',
        :applied_by_id => user.id,
        :applied_on => Time.current,
        :applied_payload => after.to_json
      )
      SenseiAuditEntry.record(:applied, :proposal => proposal, :user => user,
                                         :details => { :before => before, :after => after,
                                                       :target => 'project' })
      Rails.logger.info(
        "redmine_sensei: proposal #{proposal.id} applied to project #{project.id} by #{user.login} " \
        "(#{after.keys.join(', ')})"
      )
      proposal
    end

    def revert_project!
      project = load_project
      ensure_project_editable(project)
      applied = proposal.applied_changes
      fields = applied.keys
      raise ApplyError, 'nothing recorded to revert' if fields.empty?

      assert_project_unchanged(project, applied, 'applied')

      RedmineSensei.without_dispatch do
        as_user do
          project.safe_attributes = project_attributes_for(proposal.baseline.slice(*fields))
          assert_project_accepted(project, fields)
          raise ApplyError, project.errors.full_messages.join(', ') unless project.save
        end
      end

      proposal.update!(:status => 'reverted', :reverted_by_id => user.id,
                       :reverted_on => Time.current)
      SenseiAuditEntry.record(:reverted, :proposal => proposal, :user => user,
                                          :details => { :restored => proposal.baseline.slice(*fields),
                                                        :target => 'project' })
      Rails.logger.info("redmine_sensei: proposal #{proposal.id} reverted on project #{project.id} by #{user.login}")
      proposal
    end

    def ensure_project_editable(project)
      return if user.admin?
      return if user.allowed_to?(:edit_project, project)

      raise ApplyError, "#{user.login} is not allowed to edit project ##{project.id}"
    end

    def assert_project_unchanged(project, expected, label)
      current = project_snapshot(project, expected.keys)
      moved = expected.keys.select do |field|
        RedmineSensei.comparable_value(current[field]) != RedmineSensei.comparable_value(expected[field])
      end
      return if moved.empty?

      proposal.touch_stale!
      SenseiAuditEntry.record(:stale, :proposal => proposal,
                                       :details => { :fields => moved, :checked => label,
                                                     :target => 'project' })
      raise StaleError, "project changed since the proposal was #{label}: #{moved.join(', ')}"
    end

    # Project custom fields travel in the same bucket as issue ones; the prefix is
    # what tells the two apart here.
    def project_attributes_for(fields)
      attributes = {}
      custom_values = {}

      fields.each do |field, value|
        id = RedmineSensei.project_custom_field_id(field)
        if id.nil?
          attributes[field] = value
        else
          custom_values[id.to_s] = value
        end
      end

      attributes['custom_field_values'] = custom_values if custom_values.any?
      attributes
    end

    # safe_attributes silently drops what the writer may not set, which would
    # write a subset without telling anyone. Fail instead.
    def assert_project_accepted(project, fields)
      editable_ids = project.editable_custom_field_values(user).map { |value| value.custom_field_id.to_s }
      dropped = fields.reject do |field|
        id = RedmineSensei.project_custom_field_id(field)
        if id.nil?
          project.attribute_changed?(field)
        else
          editable_ids.include?(id.to_s)
        end
      end
      return if dropped.empty?

      raise ApplyError, "not permitted on this project: #{dropped.join(', ')}"
    end

    def project_snapshot(project, fields)
      fields.each_with_object({}) do |field, memo|
        id = RedmineSensei.project_custom_field_id(field)
        memo[field] = id.nil? ? project.read_attribute(field) : project.custom_field_value(id)
      end
    end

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
        RedmineSensei.comparable_value(current[field]) != RedmineSensei.comparable_value(expected[field])
      end
      return if moved.empty?

      proposal.touch_stale!
      SenseiAuditEntry.record(:stale, :proposal => proposal,
                                       :details => { :fields => moved, :checked => label })
      raise StaleError, "issue changed since the proposal was #{label}: #{moved.join(', ')}"
    end

    # Redmine takes custom fields in their own bucket, keyed by id as a string,
    # and filters that bucket against the fields the writer may edit. Splitting
    # them out here means the rest of the class can keep treating every field by
    # its "cf_<id>" name.
    def attributes_for(issue, fields)
      attributes = {}
      custom_values = {}

      fields.each do |field, value|
        id = RedmineSensei.custom_field_id(field)
        if id.nil?
          attributes[field] = value
        else
          custom_values[id.to_s] = value
        end
      end

      attributes['custom_field_values'] = custom_values if custom_values.any?
      attributes
    end

    # safe_attributes silently drops fields the user may not set, which would
    # apply a partial change without telling anyone. Fail instead.
    def assert_accepted(issue, fields)
      editable_ids = issue.editable_custom_field_values(user).map { |value| value.custom_field_id.to_s }
      dropped = fields.reject do |field|
        id = RedmineSensei.custom_field_id(field)
        if id.nil?
          issue.attribute_changed?(field)
        else
          editable_ids.include?(id.to_s)
        end
      end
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
      fields.each_with_object({}) do |field, memo|
        id = RedmineSensei.custom_field_id(field)
        memo[field] = id.nil? ? issue.read_attribute(field) : issue.custom_field_value(id)
      end
    end

    def note_for(issue)
      note.presence || I18n.t('sensei.journal.applied', :rule => proposal.rule&.name || '-')
    end

    def revert_note
      I18n.t('sensei.journal.reverted', :rule => proposal.rule&.name || '-')
    end
  end
end
