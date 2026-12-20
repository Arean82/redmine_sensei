# frozen_string_literal: true

require 'json'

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
      sensei_encrypt_stored_key
      sensei_record_mode_change(previous)
    end

    private

    # The form posts the key in clear text and Redmine writes the hash as it
    # arrives, so the plaintext would sit in the settings table — and therefore
    # in every dump and backup. Encrypt it after the generic save, which also
    # keeps SettingsController's own behaviour untouched.
    #
    # A key that already carries the prefix is left alone, so saving the page
    # twice does not double-encrypt, and an installation that never sets a key
    # writes nothing.
    def sensei_encrypt_stored_key
      return unless params[:id].to_s == 'redmine_sensei'
      return unless request.post?

      stored = RedmineSensei.stored_settings
      updates = {}
      %w[api_key aws_access_key aws_secret_key mcp_client_token mcp_server_token qdrant_api_key].each do |field|
        value = stored[field].to_s
        next if value.empty? || RedmineSensei.encrypted_api_key?(value)

        updates[field] = RedmineSensei.encrypt_api_key(value)
      end
      # The extra-server list is JSON, so its tokens are encrypted per entry rather
      # than as one string. Left alone when the list does not parse: the
      # administrator keeps the text they typed and can fix it.
      servers = sensei_encrypt_json_tokens(stored['mcp_client_servers'].to_s)
      updates['mcp_client_servers'] = servers if servers

      return if updates.empty?

      Setting['plugin_redmine_sensei'] = stored.merge(updates)
      Setting.clear_cache
    rescue StandardError => e
      # A failure here must never cost the administrator the save they made; the
      # key stays readable, which is what the plugin did before this existed.
      Rails.logger.warn("redmine_sensei: could not encrypt the stored key: #{e.class}: #{e.message}")
    end

    # Returns the re-serialised list, or nil when there is nothing to change.
    def sensei_encrypt_json_tokens(raw)
      text = raw.to_s.strip
      return nil if text.empty?

      list = begin
        JSON.parse(text)
      rescue StandardError
        return nil
      end
      return nil unless list.is_a?(Array)

      changed = false
      list.each do |entry|
        next unless entry.is_a?(Hash)

        token = entry['token'].to_s.strip
        next if token.empty? || RedmineSensei.encrypted_api_key?(token)

        entry['token'] = RedmineSensei.encrypt_api_key(token)
        changed = true
      end
      changed ? JSON.generate(list) : nil
    end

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
