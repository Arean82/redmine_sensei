# frozen_string_literal: true

module RedmineSensei
  # Redmine saves plugin settings generically, with no callback a plugin can
  # subscribe to, so the mode change is observed here: the previous value is read
  # before the save and the audit entry is written only when it differs.
  #
  # Prepend, not alias_method_chain: another plugin doing the same keeps the chain
  # intact. The patch is applied from init.rb at runtime, never to Redmine's files,
  # so uninstalling the plugin removes it.
  module SettingsPatch
    def plugin
      previous = sensei_mode_before_save
      super
      sensei_record_mode_change(previous)
    end

    private

    # nil means "not a Sensei save", which is what stops the audit from firing on
    # every other plugin's settings page.
    def sensei_mode_before_save
      return nil unless params[:id].to_s == 'redmine_sensei'
      return nil unless request.post?

      RedmineSensei.mode
    end

    def sensei_record_mode_change(previous)
      return if previous.nil?

      current = RedmineSensei.mode
      # Remembered either way, so the lazy reconciliation in ModeAudit does not
      # record the same change a second time.
      ModeAudit.remember(current)
      return if current == previous

      SenseiAuditEntry.record(:mode_changed, :user => User.current,
                                             :details => { :from => previous, :to => current })
    rescue StandardError => e
      # An audit failure must never cost the administrator the save they made.
      Rails.logger.warn("redmine_sensei: could not record the mode change: #{e.class}: #{e.message}")
    end
  end
end
