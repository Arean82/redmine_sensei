# frozen_string_literal: true

module RedmineSensei
  # Records mode changes without hooking Redmine's settings controller.
  #
  # Redmine offers no plugin callback when plugin settings are saved, and
  # prepending a module to SettingsController would be patching core. Instead the
  # plugin remembers the mode it last observed in its own settings and reconciles
  # when its admin pages are opened: cheap, plugin-scoped, and it still leaves an
  # audit trail naming the administrator who is looking at the page when the
  # change is first noticed.
  module ModeAudit
    SEEN_KEY = 'mode_seen'

    module_function

    def observe!(user = User.current)
      stored = RedmineSensei.stored_settings
      current = RedmineSensei.mode(stored)
      previous = stored[SEEN_KEY].to_s

      # First run after an upgrade: nothing to compare against, so remember the
      # value instead of inventing a change from null to default.
      if previous.empty?
        remember(current)
        return nil
      end
      return nil if previous == current

      entry = SenseiAuditEntry.record(:mode_changed, :user => user,
                                                    :details => { :from => previous, :to => current })
      remember(current)
      entry
    rescue StandardError => e
      Rails.logger.warn("redmine_sensei: could not record the mode change: #{e.class}: #{e.message}")
      nil
    end

    def remember(mode)
      stored = RedmineSensei.stored_settings.merge(SEEN_KEY => mode.to_s)
      Setting.send(:plugin_redmine_sensei=, stored)
    end
  end
end
