# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# The XML import on the MCP servers screen: another plugin's settings document
# becomes the fields of a SenseiMcpServer row. The document is untrusted input.
class McpImportXmlTest < ActiveSupport::TestCase
  AGILE_DOCUMENT = <<~XML.freeze
    <?xml version="1.0" encoding="UTF-8"?>
    <agile-mcp version="1">
      <server>
        <enabled>1</enabled>
        <endpoint>https://redmine.example/agile_mcp</endpoint>
        <tools>agile_project_progress, agile_sprint_list</tools>
      </server>
      <auth>
        <token>a1b2c3d4</token>
      </auth>
    </agile-mcp>
  XML

  SENSEI_DOCUMENT = <<~XML.freeze
    <?xml version="1.0" encoding="UTF-8"?>
    <sensei-mcp version="1">
      <server>
        <enabled>1</enabled>
        <chat-enabled>1</chat-enabled>
        <endpoint>https://redmine.example/sensei_mcp</endpoint>
        <instructions>Proposals only.</instructions>
      </server>
      <auth><token>deadbeef</token></auth>
      <provider>
        <model>gpt</model>
        <request-timeout>30</request-timeout>
      </provider>
    </sensei-mcp>
  XML

  def test_an_agile_document_becomes_a_server_configuration
    parsed = RedmineSensei::McpImportXml.parse(AGILE_DOCUMENT)

    assert parsed[:ok], parsed[:errors].inspect
    config = parsed[:config]
    assert_equal 'agile-mcp', config[:name]
    assert_equal 'agile__', config[:prefix]
    assert_equal 'https://redmine.example/agile_mcp', config[:url]
    assert_equal 'a1b2c3d4', config[:token]
    assert_equal true, config[:enabled]
    assert_equal %w[agile_project_progress agile_sprint_list], config[:tools]
  end

  def test_a_sensei_document_reads_its_instructions_and_timeout
    parsed = RedmineSensei::McpImportXml.parse(SENSEI_DOCUMENT)

    assert parsed[:ok], parsed[:errors].inspect
    config = parsed[:config]
    assert_equal 'sensei-mcp', config[:name]
    assert_equal 'sensei__', config[:prefix]
    assert_equal 'Proposals only.', config[:instructions]
    assert_equal 30, config[:timeout]
    assert_equal 'deadbeef', config[:token]
  end

  def test_an_api_key_is_accepted_as_the_token
    document = SENSEI_DOCUMENT.sub('<auth><token>deadbeef</token></auth>',
                                   '<auth><api-key>a1b2c3d4</api-key></auth>')

    parsed = RedmineSensei::McpImportXml.parse(document)

    assert parsed[:ok], parsed[:errors].inspect
    assert_equal 'a1b2c3d4', parsed[:config][:token]
  end

  def test_a_doctype_is_refused
    document = "<?xml version=\"1.0\"?>\n<!DOCTYPE x [<!ENTITY e SYSTEM \"file:///etc/passwd\">]>\n" + AGILE_DOCUMENT

    parsed = RedmineSensei::McpImportXml.parse(document)

    refute parsed[:ok]
    assert_equal ['A DOCTYPE is not allowed in the document'], parsed[:errors]
  end

  def test_an_empty_document_is_refused
    refute RedmineSensei::McpImportXml.parse('   ')[:ok]
  end

  def test_malformed_xml_is_refused
    refute RedmineSensei::McpImportXml.parse('<agile-mcp version="1"><server>')[:ok]
  end

  def test_a_root_that_is_not_an_mcp_document_is_refused
    parsed = RedmineSensei::McpImportXml.parse('<settings version="1"><server><endpoint>x</endpoint></server></settings>')

    refute parsed[:ok]
    assert_match(/must end in -mcp/, parsed[:errors].first)
  end

  def test_an_unknown_version_is_refused
    parsed = RedmineSensei::McpImportXml.parse(AGILE_DOCUMENT.sub('version="1"', 'version="2"'))

    refute parsed[:ok]
    assert_match(/Unsupported document version: 2/, parsed[:errors].first)
  end

  def test_a_missing_endpoint_is_refused
    parsed = RedmineSensei::McpImportXml.parse(AGILE_DOCUMENT.sub(%r{<endpoint>.*</endpoint>}, ''))

    refute parsed[:ok]
    assert_equal ['The document has no <endpoint>'], parsed[:errors]
  end

  def test_an_endpoint_that_is_not_http_is_refused
    parsed = RedmineSensei::McpImportXml.parse(AGILE_DOCUMENT.sub('https://redmine.example/agile_mcp', 'ftp://x/y'))

    refute parsed[:ok]
    assert_match(/must be an http or https address/, parsed[:errors].first)
  end

  def test_an_endpoint_with_credentials_is_refused
    parsed = RedmineSensei::McpImportXml.parse(AGILE_DOCUMENT.sub('https://redmine.example/agile_mcp',
                                                                 'https://user:secret@redmine.example/agile_mcp'))

    refute parsed[:ok]
    assert_match(/must not carry credentials/, parsed[:errors].first)
  end

  def test_a_document_without_auth_is_refused
    parsed = RedmineSensei::McpImportXml.parse(AGILE_DOCUMENT.sub(%r{<auth>.*</auth>}m, ''))

    refute parsed[:ok]
    assert_equal ['The document has no <auth> element'], parsed[:errors]
  end

  def test_an_oauth_only_document_is_refused
    oauth_only = '<auth><oauth><client-id>a</client-id><client-secret>b</client-secret>' \
                 '<token-url>https://x/token</token-url></oauth></auth>'
    document = AGILE_DOCUMENT.sub(%r{<auth>.*</auth>}m, oauth_only)

    parsed = RedmineSensei::McpImportXml.parse(document)

    refute parsed[:ok]
    assert_match(/authenticates with OAuth/, parsed[:errors].first)
  end

  def test_a_document_timeout_longer_than_the_tool_timeout_is_kept_and_warned_about
    parsed = RedmineSensei::McpImportXml.parse(SENSEI_DOCUMENT.sub('<request-timeout>30</request-timeout>',
                                                                   '<request-timeout>999</request-timeout>'))

    assert_equal 999, parsed[:config][:timeout]
    assert parsed[:warnings].any? { |warning| warning.include?('999') }
    assert parsed[:warnings].any? { |warning| warning.include?(RedmineSensei.tool_timeout.to_s) }
  end

  def test_a_missing_timeout_takes_the_tool_timeout_setting
    parsed = RedmineSensei::McpImportXml.parse(SENSEI_DOCUMENT.sub(%r{<request-timeout>.*</request-timeout>}, ''))

    assert_equal RedmineSensei.tool_timeout.to_i, parsed[:config][:timeout]
  end

  def test_a_switched_off_endpoint_is_warned_about
    parsed = RedmineSensei::McpImportXml.parse(AGILE_DOCUMENT.sub('<enabled>1</enabled>', '<enabled>0</enabled>'))

    assert_equal false, parsed[:config][:enabled]
    assert parsed[:warnings].any? { |warning| warning.include?('enabled=0') }
  end
end
