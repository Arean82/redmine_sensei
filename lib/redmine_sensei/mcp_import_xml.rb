# frozen_string_literal: true

require 'nokogiri'
require 'uri'

module RedmineSensei
  # Reads an MCP settings document — the <agile-mcp version="1"> or
  # <sensei-mcp version="1"> XML another plugin exports — into the fields of a
  # SenseiMcpServer row, so an administrator pastes the file instead of retyping
  # the address, the token and the prefix.
  #
  # The document is untrusted input: a DOCTYPE is refused outright and the parse
  # runs strict with network access off, so an external entity cannot read a
  # local file or make an outbound request. Nothing is saved here.
  module McpImportXml
    VERSION = '1'

    module_function

    # Answers { :ok => true, :config => { ... }, :warnings => [] } or
    # { :ok => false, :errors => [...] }.
    def parse(source)
      text = source.to_s.strip
      return failure('The document is empty') if text.empty?
      return failure('A DOCTYPE is not allowed in the document') if doctype?(text)

      document = load_document(text)
      return failure('The document is not valid XML') if document.nil?

      root = document.root
      return failure('The document has no root element') if root.nil?

      root_name = root.name.to_s
      return failure("The root element must end in -mcp (found <#{root_name}>)") unless root_name.end_with?('-mcp')

      version = root['version'].to_s.strip
      unless version.empty? || version == VERSION
        return failure("Unsupported document version: #{version} (only #{VERSION} is understood)")
      end

      server = root.at_xpath('server')
      return failure('The document has no <server> element') if server.nil?

      endpoint = text_at(server, 'endpoint')
      return failure('The document has no <endpoint>') if endpoint.empty?

      endpoint_error = validate_endpoint(endpoint)
      return failure(endpoint_error) if endpoint_error

      token, token_error = auth_token(root.at_xpath('auth'))
      return failure(token_error) if token_error

      warnings = []
      enabled = flag_at(server, 'enabled')
      warnings << 'the document switches the endpoint off (enabled=0)' if enabled == false

      tools = list_at(server, 'tools')
      warnings << "the document declares tools #{tools.join(', ')}" if tools.any?

      timeout = timeout_at(server, root.at_xpath('provider'))
      if timeout > default_timeout
        warnings << "request-timeout #{timeout}s is longer than the tool timeout (#{default_timeout}s)"
      end

      config = {
        :name => default_name(root_name, endpoint),
        :url => endpoint,
        :token => token,
        :prefix => default_prefix(root_name, endpoint),
        :enabled => enabled != false,
        :instructions => text_at(server, 'instructions'),
        :timeout => timeout,
        :cache_minutes => default_cache_minutes,
        :tools => tools
      }
      { :ok => true, :config => config, :warnings => warnings }
    end

    def auth_token(node)
      return [nil, 'The document has no <auth> element'] if node.nil?

      oauth = node.at_xpath('oauth')
      if oauth
        return [nil, 'The document authenticates with OAuth, which an MCP server row does not hold; use a token'] if
          api_key_at(node).empty?
      end

      api_key = api_key_at(node)
      return [nil, 'The document has no <token> or <api-key>'] if api_key.empty?

      [api_key, nil]
    end

    # Every exporter writes the credential differently: <token> here, <api-key>
    # in a hand-written document. Both mean the same bearer token.
    def api_key_at(node)
      value = text_at(node, 'token')
      value.empty? ? text_at(node, 'api-key') : value
    end

    def load_document(text)
      Nokogiri::XML(text) { |config| config.strict.nonet }
    rescue Nokogiri::XML::SyntaxError
      nil
    end

    def doctype?(text)
      text.include?('<!DOCTYPE') || text.include?('<!ENTITY')
    end

    def validate_endpoint(endpoint)
      uri = URI.parse(endpoint.to_s)
      unless %w[http https].include?(uri.scheme.to_s.downcase) && uri.host.present?
        return "The endpoint must be an http or https address: #{endpoint}"
      end
      return 'The endpoint must not carry credentials in the address' if uri.userinfo.present?

      nil
    rescue URI::InvalidURIError, ArgumentError
      "The endpoint is not a valid address: #{endpoint}"
    end

    # "agile-mcp" becomes the row name "agile-mcp": the name is part of every tool
    # name, so it stays to the characters the model allows. A document whose root
    # carries no usable name is labelled from its endpoint host.
    def default_name(root_name, endpoint = '')
      name = root_name.to_s
      name.empty? ? host_label(endpoint) : name
    end

    # "agile-mcp" becomes "agile__": the tool prefix is the first part of the root
    # name. A root without one falls back to the endpoint host.
    def default_prefix(root_name, endpoint = '')
      base = root_name.to_s
      base = base[0..-5] if base.end_with?('-mcp')
      base = base.tr('^a-zA-Z0-9_', '')
      base = host_label(endpoint) if base.empty?
      "#{base}__"
    end

    # "https://mcp.example.com/x" labels a row "mcp": the first label of the host,
    # reduced to the characters a server name may contain, which is the same rule
    # the manual "New server" form reads a blank name by.
    def host_label(endpoint)
      host = URI.parse(endpoint.to_s).host.to_s
      label = host.split('.').first.to_s.tr('^a-zA-Z0-9_', '')
      label.empty? ? endpoint.to_s.tr('^a-zA-Z0-9_', '') : label
    rescue URI::InvalidURIError, ArgumentError
      ''
    end

    # The row's own defaults, not a second copy of them: a server created by hand
    # and one created from a document must agree on what an absent value means.
    def default_cache_minutes
      SenseiMcpServer.column_defaults['cache_minutes'].to_i
    end

    # A document that carries no request-timeout is given the tool loop's own
    # timeout, the same number the run is allowed to wait for a tool.
    def default_timeout
      RedmineSensei.tool_timeout.to_i
    end

    def text_at(node, name)
      return '' if node.nil?

      child = node.at_xpath(name)
      child.nil? ? '' : child.text.to_s.strip
    end

    def flag_at(node, name)
      value = text_at(node, name)
      return nil if value.empty?

      !%w[0 false no off].include?(value.downcase)
    end

    def integer_at(node, name)
      value = text_at(node, name)
      value.empty? ? nil : value.to_i
    end

    def timeout_at(*nodes)
      value = nil
      nodes.each do |node|
        value = integer_at(node, 'request-timeout')
        break unless value.nil?
      end
      return default_timeout if value.nil? || value <= 0

      value
    end

    def list_at(node, name)
      text = text_at(node, name).tr("\t\r\n", '   ')
      text.split(',').flat_map { |part| part.split(' ') }.map(&:strip).reject(&:empty?)
    end

    def failure(*messages)
      { :ok => false, :errors => messages.flatten.map(&:to_s) }
    end
  end
end
