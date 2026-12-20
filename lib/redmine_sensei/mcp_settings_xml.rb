# frozen_string_literal: true

require 'cgi'

module RedmineSensei
  # The server-mode MCP settings as an XML document, so the file can be handed to
  # another plugin instead of copying the fields by hand. The token is written in
  # clear text on purpose: the file is the credential and has to carry it.
  module McpSettingsXml
    module_function

    def render(endpoint:, settings:)
      lines = []
      lines << '<?xml version="1.0" encoding="UTF-8"?>'
      lines << '<sensei-mcp version="1">'
      lines << '  <server>'
      lines << "    <enabled>#{flag(settings['mcp_enabled'])}</enabled>"
      lines << "    <chat-enabled>#{flag(settings['mcp_chat_enabled'])}</chat-enabled>"
      lines << "    <endpoint>#{escape(endpoint)}</endpoint>"
      lines << "    <instructions>#{escape(settings['mcp_instructions'])}</instructions>"
      lines << '  </server>'
      lines << '  <auth>'
      lines << "    <token>#{escape(RedmineSensei.mcp_server_token(settings))}</token>"
      lines << '  </auth>'
      lines << '  <provider>'
      lines << "    <model>#{escape(settings['model'])}</model>"
      lines << "    <max-output-tokens>#{escape(settings['max_output_tokens'])}</max-output-tokens>"
      lines << "    <request-timeout>#{escape(settings['request_timeout'])}</request-timeout>"
      lines << '  </provider>'
      lines << '</sensei-mcp>'
      lines.join("\n") + "\n"
    end

    def flag(value)
      value.to_s == '1' ? '1' : '0'
    end

    def escape(value)
      CGI.escapeHTML(value.to_s)
    end
  end
end
