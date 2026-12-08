# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# Native Claude and native Gemini, not just their OpenAI-compatible layers. The
# adapters own the wire format; this file pins the parts that differ per provider:
# URL shape, auth header, body shaping, reply parsing, tool normalisation,
# streaming deltas and embeddings.
class SenseiProtocolsTest < ActiveSupport::TestCase
  def settings(protocol, endpoint = 'https://api.example.com/v1')
    { 'protocol' => protocol, 'endpoint' => endpoint, 'model' => 'm' }
  end

  # --- detection ------------------------------------------------------------

  def test_auto_detects_the_protocol_from_the_endpoint_host
    assert_equal 'anthropic', RedmineSensei.protocol_name(settings('auto', 'https://api.anthropic.com/v1'))
    assert_equal 'gemini',
                 RedmineSensei.protocol_name(settings('auto', 'https://generativelanguage.googleapis.com/v1beta'))
    assert_equal 'vertex',
                 RedmineSensei.protocol_name(settings('auto', 'https://us-central1-aiplatform.googleapis.com/v1'))
    assert_equal 'cohere', RedmineSensei.protocol_name(settings('auto', 'https://api.cohere.com'))
    assert_equal 'bedrock',
                 RedmineSensei.protocol_name(settings('auto', 'https://bedrock-runtime.us-east-1.amazonaws.com'))
    assert_equal 'openai', RedmineSensei.protocol_name(settings('auto', 'https://api.deepseek.com/v1'))
    assert_equal 'openai', RedmineSensei.protocol_name(settings('auto', 'http://localhost:11434/v1'))
  end

  def test_an_empty_protocol_detects_from_the_endpoint
    assert_equal 'anthropic', RedmineSensei.protocol_name(settings('', 'https://api.anthropic.com/v1'))
  end

  def test_an_explicit_protocol_wins_over_detection
    assert_equal 'openai', RedmineSensei.protocol_name(settings('openai', 'https://api.anthropic.com/v1'))
  end

  def test_an_explicit_protocol_wins_over_detection
    # A proxy in front of Claude hides the host, so the setting has to win.
    assert_equal 'anthropic',
                 RedmineSensei.protocol_name(settings('anthropic', 'https://llm.internal/v1'))
  end

  def test_an_unknown_protocol_value_falls_back_to_detection
    assert_equal 'openai', RedmineSensei.protocol_name(settings('nonsense', 'https://api.example.com/v1'))
  end

  # --- capability flags -----------------------------------------------------

  def test_capability_flags_per_protocol
    openai = RedmineSensei::Protocols::OpenAI
    anthropic = RedmineSensei::Protocols::Anthropic
    gemini = RedmineSensei::Protocols::Gemini

    assert openai.supports_tools?
    assert openai.supports_schema?
    assert openai.supports_embeddings?

    assert anthropic.supports_tools?
    refute anthropic.supports_schema?, 'no native structured output on Claude'
    refute anthropic.supports_embeddings?, 'Anthropic has no embeddings API'

    assert gemini.supports_tools?
    refute gemini.supports_schema?
    assert gemini.supports_embeddings?
  end

  # --- Anthropic ------------------------------------------------------------

  # Not named `message`: Minitest calls that on the test instance to build a
  # failure message, and shadowing it breaks every assertion in the file.
  def msg(role, text)
    { :role => role, :content => text }
  end

  def test_anthropic_uses_messages_path_and_api_key_header
    adapter = RedmineSensei::Protocols::Anthropic

    assert_equal 'https://api.anthropic.com/v1/messages',
                 adapter.url('https://api.anthropic.com/v1', 'claude-sonnet-4')
    headers = adapter.headers('secret', 'https://api.anthropic.com/v1')
    assert_equal 'secret', headers['x-api-key']
    assert_equal '2023-06-01', headers['anthropic-version']
    refute headers.key?('Authorization')
  end

  def test_anthropic_hoists_the_system_prompt_and_requires_max_tokens
    body = JSON.parse(
      RedmineSensei::Protocols::Anthropic.body(
        [msg('system', 'be terse'), msg('user', 'hi')],
        :model => 'claude-sonnet-4', :temperature => 0.2
      )
    )

    assert_equal 'be terse', body['system']
    assert_equal 1024, body['max_tokens'], 'max_tokens is required by the API'
    assert_equal 1, body['messages'].size, 'the system message is not part of messages'
    assert_equal 'user', body['messages'].first['role']
    assert_equal [{ 'type' => 'text', 'text' => 'hi' }], body['messages'].first['content']
  end

  def test_anthropic_converts_tool_calls_and_tool_results
    assistant = { :role => 'assistant', :content => nil,
                  :tool_calls => [{ 'id' => 'call_1',
                                    'function' => { 'name' => 'read_issue',
                                                    'arguments' => '{"id":7}' } }] }
    tool = { :role => 'tool', :tool_call_id => 'call_1', :name => 'read_issue', :content => '{"id":7}' }

    body = JSON.parse(
      RedmineSensei::Protocols::Anthropic.body([msg('user', 'go'), assistant, tool],
                                               :model => 'm', :temperature => 0)
    )

    use = body['messages'][1]['content'].first
    assert_equal 'tool_use', use['type']
    assert_equal 'read_issue', use['name']
    assert_equal({ 'id' => 7 }, use['input'], 'arguments are parsed into an object')

    result = body['messages'][2]['content'].first
    assert_equal 'tool_result', result['type']
    assert_equal 'call_1', result['tool_use_id']
  end

  def test_anthropic_tool_definitions_use_input_schema
    tool = { 'type' => 'function',
             'function' => { 'name' => 'read_issue', 'description' => 'read',
                             'parameters' => { 'type' => 'object', 'properties' => {} } } }
    body = JSON.parse(
      RedmineSensei::Protocols::Anthropic.body([msg('user', 'x')],
                                               :model => 'm', :temperature => 0, :tools => [tool])
    )

    definition = body['tools'].first
    assert_equal 'read_issue', definition['name']
    assert_equal 'object', definition['input_schema']['type']
    refute definition.key?('function')
  end

  def test_anthropic_parses_text_blocks_tool_use_and_usage
    body = { 'model' => 'claude-x', 'stop_reason' => 'tool_use',
             'content' => [{ 'type' => 'text', 'text' => 'thinking' },
                           { 'type' => 'tool_use', 'id' => 'tu_1', 'name' => 'read_issue',
                             'input' => { 'id' => 7 } }],
             'usage' => { 'input_tokens' => 11, 'output_tokens' => 5 } }

    parsed = RedmineSensei::Protocols::Anthropic.parse(body, :model => 'm', :latency => 9)

    assert_equal 'thinking', parsed.content
    assert_equal 11, parsed.prompt_tokens
    assert_equal 5, parsed.completion_tokens
    assert_equal 'read_issue', parsed.tool_calls.first['function']['name']
    assert_equal '{"id":7}', parsed.tool_calls.first['function']['arguments'],
                 'calls are normalised to the OpenAI shape so the tool loop is unchanged'
  end

  def test_anthropic_streams_text_deltas_only
    chunk = [
      'event: content_block_delta',
      'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Hel"}}',
      '',
      'event: content_block_delta',
      'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"lo"}}'
    ].join("\n")

    assert_equal %w[Hel lo], RedmineSensei::Protocols::Anthropic.deltas(chunk)
  end

  # --- Gemini ---------------------------------------------------------------

  def test_gemini_puts_the_model_in_the_path_and_the_key_in_a_header
    adapter = RedmineSensei::Protocols::Gemini

    assert_equal 'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-pro:generateContent',
                 adapter.url('https://generativelanguage.googleapis.com/v1beta', 'gemini-2.5-pro')
    assert_includes adapter.stream_url('https://x/v1beta', 'gemini-2.5-pro'), 'alt=sse'
    assert_equal 'secret', adapter.headers('secret', 'https://x')['x-goog-api-key']
  end

  def test_gemini_renames_assistant_to_model_and_hoists_the_system_prompt
    body = JSON.parse(
      RedmineSensei::Protocols::Gemini.body(
        [msg('system', 'be terse'), msg('user', 'hi'), msg('assistant', 'hello')],
        :model => 'm', :temperature => 0.2
      )
    )

    assert_equal 'be terse', body['systemInstruction']['parts'].first['text']
    assert_equal %w[user model], body['contents'].map { |row| row['role'] }
    assert_equal [{ 'text' => 'hi' }], body['contents'].first['parts']
  end

  def test_gemini_sanitises_the_tool_schema
    schema = { 'type' => 'object', 'additionalProperties' => false,
               'properties' => { 'id' => { 'type' => 'integer', 'description' => 'x' } } }
    tool = { 'type' => 'function',
             'function' => { 'name' => 'read_issue', 'parameters' => schema } }
    body = JSON.parse(
      RedmineSensei::Protocols::Gemini.body([msg('user', 'x')],
                                            :model => 'm', :temperature => 0, :tools => [tool])
    )

    parameters = body['tools'].first['functionDeclarations'].first['parameters']
    refute parameters.key?('additionalProperties'), 'Gemini rejects this key'
    assert_equal 'object', parameters['type']
    assert_equal 'integer', parameters['properties']['id']['type']
  end

  def test_gemini_converts_a_tool_result_to_a_function_response
    tool = { :role => 'tool', :tool_call_id => 'x', :name => 'read_issue', :content => '{"ok":true}' }
    body = JSON.parse(
      RedmineSensei::Protocols::Gemini.body([msg('user', 'go'), tool], :model => 'm', :temperature => 0)
    )

    response = body['contents'].last['parts'].first['functionResponse']
    assert_equal 'read_issue', response['name']
    assert_equal '{"ok":true}', response['response']['result']
  end

  def test_gemini_parses_text_and_function_calls
    body = { 'candidates' => [{ 'content' => { 'parts' => [
      { 'text' => 'answer' },
      { 'functionCall' => { 'name' => 'read_issue', 'args' => { 'id' => 7 } } }
    ] } }],
             'usageMetadata' => { 'promptTokenCount' => 4, 'candidatesTokenCount' => 2 } }

    parsed = RedmineSensei::Protocols::Gemini.parse(body, :model => 'm', :latency => 1)

    assert_equal 'answer', parsed.content
    assert_equal 4, parsed.prompt_tokens
    assert_equal 2, parsed.completion_tokens
    assert_equal 'read_issue', parsed.tool_calls.first['function']['name']
    assert_equal '{"id":7}', parsed.tool_calls.first['function']['arguments']
  end

  def test_gemini_streams_candidate_text_parts
    chunk = 'data: {"candidates":[{"content":{"parts":[{"text":"Hel"}]}}]}' + "\n" +
            'data: {"candidates":[{"content":{"parts":[{"text":"lo"}]}}]}'

    assert_equal %w[Hel lo], RedmineSensei::Protocols::Gemini.deltas(chunk)
  end

  # --- embeddings -----------------------------------------------------------

  def test_anthropic_reports_no_embedding_endpoint
    adapter = RedmineSensei::Protocols::Anthropic

    assert_nil adapter.embeddings_url('https://api.anthropic.com/v1', 'claude-x')
    refute adapter.supports_embeddings?
  end

  def test_gemini_embeddings_path_body_and_parse
    adapter = RedmineSensei::Protocols::Gemini

    assert_equal 'https://x/v1beta/models/text-embedding-004:embedContent',
                 adapter.embeddings_url('https://x/v1beta', 'text-embedding-004')
    assert_equal 'hi', JSON.parse(adapter.embeddings_body('hi', 'm'))['content']['parts'].first['text']
    assert_equal [0.5, 0.25],
                 adapter.parse_embeddings({ 'embedding' => { 'values' => [0.5, 0.25] } })
  end

  # --- the client defers to the adapter -------------------------------------

  class FakeHttp
    attr_reader :requests

    def initialize(responses)
      @responses = responses
      @requests = []
    end

    def request(request)
      @requests << request
      @responses.shift
    end
  end

  def http_response(body)
    result = Net::HTTPOK.new('1.1', '200', '')
    result.instance_variable_set(:@body, body)
    result.instance_variable_set(:@read, true)
    result
  end

  def client_for(settings, responses)
    @http = FakeHttp.new(responses)
    RedmineSensei::LlmClient.new(settings, :api_key => 'secret',
                                           :http_factory => ->(_uri) { @http },
                                           :sleeper => ->(_s) {})
  end

  def test_the_client_posts_to_the_anthropic_path_with_anthropic_headers
    settings = { 'protocol' => 'anthropic', 'endpoint' => 'https://api.anthropic.com/v1',
                 'model' => 'claude-sonnet-4' }
    body = { 'content' => [{ 'type' => 'text', 'text' => '{"answer":"ok"}' }],
             'usage' => { 'input_tokens' => 1, 'output_tokens' => 2 } }.to_json

    result = client_for(settings, [http_response(body)])
             .chat([{ :role => 'user', :content => 'hi' }])

    request = @http.requests.first
    assert_equal '/v1/messages', request.path
    assert_equal 'secret', request['x-api-key']
    assert_equal '2023-06-01', request['anthropic-version']
    assert_nil request['Authorization']
    assert_equal '{"answer":"ok"}', result.content
  end

  def test_the_client_posts_to_the_gemini_path_with_a_key_header
    settings = { 'protocol' => 'gemini',
                 'endpoint' => 'https://generativelanguage.googleapis.com/v1beta',
                 'model' => 'gemini-2.5-flash' }
    body = { 'candidates' => [{ 'content' => { 'parts' => [{ 'text' => '{"answer":"ok"}' }] } }] }.to_json

    result = client_for(settings, [http_response(body)])
             .chat([{ :role => 'user', :content => 'hi' }])

    request = @http.requests.first
    assert_equal '/v1beta/models/gemini-2.5-flash:generateContent', request.path
    assert_equal 'secret', request['x-goog-api-key']
    assert_nil request['Authorization'], 'the key must not travel in the URL or a bearer header'
    assert_equal '{"answer":"ok"}', result.content
  end

  def test_embedding_is_skipped_without_a_provider_endpoint
    settings = { 'protocol' => 'anthropic', 'endpoint' => 'https://api.anthropic.com/v1',
                 'model' => 'claude-sonnet-4', 'embedding_model' => 'text-embedding-3-small' }
    # No HTTP response queued: if the client tried to embed, the fake would raise.
    assert_nil client_for(settings, []).embed('some text', model: 'text-embedding-3-small')
  end

  def test_a_protocol_without_schema_asks_for_plain_text_once
    settings = { 'protocol' => 'anthropic', 'endpoint' => 'https://api.anthropic.com/v1', 'model' => 'm' }
    body = { 'content' => [{ 'type' => 'text', 'text' => '{}' }] }.to_json

    client_for(settings, [http_response(body)])
      .chat([{ :role => 'user', :content => 'x' }], :schema => { 'type' => 'object' })

    assert_equal 1, @http.requests.size, 'no json_schema retry ladder on Anthropic'
    refute_includes @http.requests.first.body.to_s, 'response_format'
  end

  # --- contributed protocols ------------------------------------------------
  #
  # "Any provider" cannot mean a fixed list this plugin curates: a provider added
  # next year is a registration, not a core change.

  module FakeAdapter
    module_function

    def url(endpoint, _model) = "#{endpoint}/fake"
    def headers(api_key, _endpoint) = { 'x-fake' => api_key.to_s }
    def body(_messages, **) = '{}'
    def parse(_body, model:, latency:) = RedmineSensei::LlmClient::Response.new(:content => 'fake', :model => model, :latency_ms => latency)
    def no_content?(response) = response.content.nil?
    def deltas(_chunk) = []
    def models_url(endpoint) = "#{endpoint}/models"
    def parse_models(_body) = ['fake-model']
    def supports_tools? = false
    def supports_embeddings? = false
    def supports_schema? = false
  end

  def setup
    RedmineSensei.reset_protocols!
  end

  def teardown
    RedmineSensei.reset_protocols!
  end

  def test_a_plugin_can_register_a_protocol
    RedmineSensei.register_protocol('fake', FakeAdapter)

    assert_includes RedmineSensei.protocol_names, 'fake'
    assert_equal 'fake', RedmineSensei.protocol_name(settings('fake'))
    assert_equal FakeAdapter, RedmineSensei.protocol(settings('fake'))
  end

  def test_a_contributed_host_is_detected_from_the_endpoint
    RedmineSensei.register_protocol('fake', FakeAdapter)
    RedmineSensei.register_protocol_host('llm.example.org', 'fake')

    assert_equal 'fake', RedmineSensei.protocol_name(settings('auto', 'https://llm.example.org/v1'))
  end

  def test_a_more_specific_host_wins
    RedmineSensei.register_protocol('fake', FakeAdapter)
    RedmineSensei.register_protocol_host('example.org', 'cohere')
    RedmineSensei.register_protocol_host('llm.example.org', 'fake')

    assert_equal 'fake', RedmineSensei.protocol_name(settings('auto', 'https://llm.example.org/v1'))
    assert_equal 'cohere', RedmineSensei.protocol_name(settings('auto', 'https://api.example.org/v1'))
  end

  def test_an_incomplete_adapter_is_refused
    error = assert_raises(RedmineSensei::Protocols::InvalidProtocol) do
      RedmineSensei.register_protocol('broken', Module.new)
    end

    assert_includes error.message, 'missing'
  end

  def test_auto_cannot_be_registered_as_a_custom_protocol
    error = assert_raises(RedmineSensei::Protocols::InvalidProtocol) do
      RedmineSensei.register_protocol('auto', FakeAdapter)
    end

    assert_includes error.message, 'built in'
  end

  def test_a_built_in_name_cannot_be_replaced
    error = assert_raises(RedmineSensei::Protocols::InvalidProtocol) do
      RedmineSensei.register_protocol('openai', FakeAdapter)
    end

    assert_includes error.message, 'built in'
  end

  def test_a_contributed_protocol_is_used_by_the_client
    RedmineSensei.register_protocol('fake', FakeAdapter)
    settings = { 'protocol' => 'fake', 'endpoint' => 'https://llm.example.org/v1', 'model' => 'fake-model' }

    result = client_for(settings, [http_response('{}')]).chat([{ :role => 'user', :content => 'hi' }])

    assert_equal '/v1/fake', @http.requests.first.path
    assert_equal 'secret', @http.requests.first['x-fake']
    assert_equal 'fake', result.content
  end

  def test_reset_drops_contributed_protocols
    RedmineSensei.register_protocol('fake', FakeAdapter)
    RedmineSensei.reset_protocols!

    refute_includes RedmineSensei.protocol_names, 'fake'
    assert_equal 'openai', RedmineSensei.protocol_name(settings('auto', 'https://api.example.com/v1'))
  end

  def test_the_built_ins_are_always_available_in_order
    assert_equal %w[openai anthropic gemini cohere vertex bedrock], RedmineSensei.protocol_names.first(6)
  end


  # --- Cohere, Vertex and Bedrock -------------------------------------------

  def test_cohere_uses_v2_chat_and_bearer_auth
    assert_equal 'https://api.cohere.com/v2/chat', RedmineSensei::Protocols::Cohere.url('https://api.cohere.com', 'command-r')
    assert_equal 'https://api.cohere.com/v2/chat', RedmineSensei::Protocols::Cohere.url('https://api.cohere.com/v2', 'command-r')
    assert_equal 'Bearer k', RedmineSensei::Protocols::Cohere.headers('k', '')['Authorization']
  end

  def test_cohere_reads_content_blocks_and_usage_tokens
    body = { 'message' => { 'content' => [{ 'type' => 'text', 'text' => 'hello' }] },
             'usage' => { 'tokens' => { 'input_tokens' => 3, 'output_tokens' => 4 } } }
    response = RedmineSensei::Protocols::Cohere.parse(body, :model => 'command-r', :latency => 5)

    assert_equal 'hello', response.content
    assert_equal 3, response.prompt_tokens
    assert_equal 4, response.completion_tokens
  end

  def test_cohere_streams_content_delta
    line = 'data: ' + { 'type' => 'content-delta',
                        'delta' => { 'message' => { 'content' => { 'text' => 'hi' } } } }.to_json
    assert_equal ['hi'], RedmineSensei::Protocols::Cohere.deltas(line)
  end

  def test_cohere_is_detected_from_its_host
    assert_equal 'cohere', RedmineSensei::Protocols.detect('https://api.cohere.com')
  end

  def test_vertex_builds_the_publisher_path
    base = 'https://us-central1-aiplatform.googleapis.com/v1/projects/p/locations/l/publishers/google/models'
    assert_equal "#{base}/gemini-2.0-flash:generateContent",
                 RedmineSensei::Protocols::Vertex.url(base, 'gemini-2.0-flash')
  end

  def test_vertex_sends_an_oauth_bearer_token
    assert_equal 'Bearer tok', RedmineSensei::Protocols::Vertex.headers('tok', '')['Authorization']
  end

  def test_vertex_shares_the_gemini_body_and_parsing
    body = { 'candidates' => [{ 'content' => { 'parts' => [{ 'text' => 'v' }] } }] }
    parsed = JSON.parse(RedmineSensei::Protocols::Vertex.body([{ :role => 'user', :content => 'x' }],
                                              :model => 'm', :temperature => 0.2))
    assert body['candidates']
    assert parsed['contents']
    assert_equal 'v', RedmineSensei::Protocols::Vertex.parse(body, :model => 'm', :latency => 1).content
  end

  def test_vertex_supports_embeddings_through_predict
    base = 'https://us-central1-aiplatform.googleapis.com/v1/projects/p/locations/l/publishers/google/models'
    assert RedmineSensei::Protocols::Vertex.supports_embeddings?
    assert_equal "#{base}/text-embedding-005:predict",
                 RedmineSensei::Protocols::Vertex.embeddings_url(base, 'text-embedding-005')
    assert_equal %w[instances],
                 JSON.parse(RedmineSensei::Protocols::Vertex.embeddings_body('x', 'm')).keys
    assert_equal [0.5, 0.25],
                 RedmineSensei::Protocols::Vertex.parse_embeddings(
                   { 'predictions' => [{ 'embeddings' => { 'values' => [0.5, 0.25] } }] }
                 )
  end

  def test_vertex_is_detected_from_aiplatform
    assert_equal 'vertex', RedmineSensei::Protocols.detect('https://us-central1-aiplatform.googleapis.com/v1')
  end

  def test_bedrock_signs_the_request_with_sigv4
    RedmineSensei.stubs(:aws_access_key).returns('AKIAEXAMPLE')
    RedmineSensei.stubs(:aws_secret_key).returns('secret')
    RedmineSensei.stubs(:aws_session_token).returns('')
    RedmineSensei.stubs(:aws_region).returns('us-east-1')

    request = Net::HTTP::Post.new('/model/anthropic.claude-3/invoke')
    request['host'] = 'bedrock-runtime.us-east-1.amazonaws.com'
    request['content-type'] = 'application/json'
    request.body = '{"a":1}'
    RedmineSensei::Protocols::Bedrock.sign(request, URI.parse('https://bedrock-runtime.us-east-1.amazonaws.com/model/anthropic.claude-3/invoke'))

    auth = request['authorization']
    assert auth.start_with?('AWS4-HMAC-SHA256 Credential=AKIAEXAMPLE/')
    assert_includes auth, '/us-east-1/bedrock/aws4_request'
    assert_includes auth, 'SignedHeaders=content-type;host;x-amz-content-sha256;x-amz-date'
    assert_equal Digest::SHA256.hexdigest('{"a":1}'), request['x-amz-content-sha256']
  end

  def test_bedrock_builds_a_titan_body
    parsed = JSON.parse(RedmineSensei::Protocols::Bedrock.body(
                          [{ :role => 'user', :content => 'hi' }],
                          :model => 'amazon.titan-text-express-v1', :temperature => 0.3,
                          :max_tokens => 64
                        ))
    assert_equal 'user: hi', parsed['inputText']
    assert_equal 64, parsed['textGenerationConfig']['maxTokenCount']
  end

  def test_bedrock_builds_a_llama_body
    parsed = JSON.parse(RedmineSensei::Protocols::Bedrock.body(
                          [{ :role => 'user', :content => 'hi' }],
                          :model => 'meta.llama3-70b-instruct-v1:0', :temperature => 0.3
                        ))
    assert_equal 'user: hi', parsed['prompt']
    assert_equal 512, parsed['max_gen_len']
  end

  def test_bedrock_builds_a_mistral_body
    parsed = JSON.parse(RedmineSensei::Protocols::Bedrock.body(
                          [{ :role => 'user', :content => 'hi' }],
                          :model => 'mistral.mistral-7b-instruct-v0:2', :temperature => 0.1
                        ))
    assert_equal 'user: hi', parsed['prompt']
  end

  def test_bedrock_builds_a_cohere_body
    parsed = JSON.parse(RedmineSensei::Protocols::Bedrock.body(
                          [{ :role => 'user', :content => 'hi' }],
                          :model => 'cohere.command-text-v14', :temperature => 0.1
                        ))
    assert_equal 'user: hi', parsed['message']
  end

  def test_bedrock_parses_each_family
    titan = RedmineSensei::Protocols::Bedrock.parse(
      { 'results' => [{ 'outputText' => 't', 'tokenCount' => 2 }], 'inputTextTokenCount' => 1 },
      :model => 'amazon.titan-text-express-v1', :latency => 1
    )
    llama = RedmineSensei::Protocols::Bedrock.parse({ 'generation' => 'l' },
                                                   :model => 'meta.llama3-8b-instruct-v1:0', :latency => 1)
    mistral = RedmineSensei::Protocols::Bedrock.parse({ 'outputs' => [{ 'text' => 'm' }] },
                                                     :model => 'mistral.mistral-7b-instruct-v0:2', :latency => 1)
    cohere = RedmineSensei::Protocols::Bedrock.parse({ 'text' => 'c' },
                                                    :model => 'cohere.command-text-v14', :latency => 1)

    assert_equal 't', titan.content
    assert_equal 1, titan.prompt_tokens
    assert_equal 2, titan.completion_tokens
    assert_equal 'l', llama.content
    assert_equal 'm', mistral.content
    assert_equal 'c', cohere.content
  end

  def test_bedrock_refuses_an_unknown_model
    error = assert_raises(RedmineSensei::LlmClient::ConfigurationError) do
      RedmineSensei::Protocols::Bedrock.body([{ :role => 'user', :content => 'x' }],
                              :model => 'stability.sd3', :temperature => 0.1)
    end
    assert_includes error.message, 'not a family this adapter knows'
  end

  def test_bedrock_adds_the_bedrock_anthropic_version
    parsed = JSON.parse(RedmineSensei::Protocols::Bedrock.body([{ :role => 'user', :content => 'x' }],
                                                :model => 'anthropic.claude-3', :temperature => 0.1,
                                                :max_tokens => 64))
    assert_equal 'bedrock-2023-05-31', parsed['anthropic_version']
  end

  def test_every_bedrock_family_streams_through_the_event_stream
    base = 'https://bedrock-runtime.us-east-1.amazonaws.com'
    %w[anthropic.claude-3 amazon.titan-text-express-v1 meta.llama3-8b-instruct-v1:0
       mistral.mistral-7b-instruct-v0:2 cohere.command-text-v14].each do |model|
      assert_equal "#{base}/model/#{model}/invoke-with-response-stream",
                   RedmineSensei::Protocols::Bedrock.stream_url(base, model), model
    end
  end

  def test_every_bedrock_family_can_call_tools
    bedrock = RedmineSensei::Protocols::Bedrock
    %w[anthropic.claude-3 cohere.command-r-v1:0 amazon.titan-text-express-v1
       meta.llama3-8b-instruct-v1:0 mistral.mistral-7b-instruct-v0:2].each do |model|
      assert bedrock.supports_tools?(model), model
    end
    # Claude and Cohere declare tools in their own bodies; Llama and Mistral get
    # them natively through Converse; Titan has no tool support upstream at all and
    # is the only family still using the prompt envelope.
    assert bedrock.native_tools?('anthropic.claude-3')
    assert bedrock.native_tools?('cohere.command-r-v1:0')
    assert bedrock.native_tools?('meta.llama3-8b-instruct-v1:0')
    assert bedrock.native_tools?('mistral.mistral-7b-instruct-v0:2')
    assert bedrock.emulated_tools?('amazon.titan-text-express-v1')
    refute bedrock.emulated_tools?('meta.llama3-8b-instruct-v1:0')
  end

  def test_converse_is_used_for_llama_and_mistral_only_when_tools_are_present
    bedrock = RedmineSensei::Protocols::Bedrock
    base = 'https://bedrock-runtime.us-east-1.amazonaws.com'
    tools = [{ 'type' => 'function', 'function' => { 'name' => 'read_issue' } }]

    %w[meta.llama3-8b-instruct-v1:0 mistral.mistral-7b-instruct-v0:2].each do |model|
      assert_equal "#{base}/model/#{model}/converse",
                   bedrock.request_target(base, model, tools), model
      assert_equal "#{base}/model/#{model}/invoke",
                   bedrock.request_target(base, model, nil), model
    end

    # Titan has no tool support, and streaming keeps the invoke path because
    # Converse streams a different event shape.
    assert_equal "#{base}/model/amazon.titan-text-express-v1/invoke",
                 bedrock.request_target(base, 'amazon.titan-text-express-v1', tools)
    assert_equal "#{base}/model/meta.llama3-8b-instruct-v1:0/invoke",
                 bedrock.request_target(base, 'meta.llama3-8b-instruct-v1:0', tools, :stream => true)
  end

  def test_the_converse_body_carries_a_standard_tool_spec
    tools = [{ 'type' => 'function',
               'function' => { 'name' => 'read_issue', 'description' => 'Read one issue',
                               'parameters' => { 'type' => 'object',
                                                 'properties' => { 'id' => { 'type' => 'integer' } } } } }]
    parsed = JSON.parse(RedmineSensei::Protocols::Bedrock.body(
                          [{ :role => 'system', :content => 'be terse' },
                           { :role => 'user', :content => 'look at 42' }],
                          :model => 'meta.llama3-8b-instruct-v1:0', :temperature => 0.2,
                          :max_tokens => 200, :tools => tools
                        ))

    assert_equal [{ 'text' => 'be terse' }], parsed['system']
    assert_equal [{ 'role' => 'user', 'content' => [{ 'text' => 'look at 42' }] }], parsed['messages']
    assert_equal 200, parsed.dig('inferenceConfig', 'maxTokens')
    spec = parsed.dig('toolConfig', 'tools', 0, 'toolSpec')
    assert_equal 'read_issue', spec['name']
    assert_equal 'integer', spec.dig('inputSchema', 'json', 'properties', 'id', 'type')
  end

  def test_a_converse_reply_becomes_a_normalised_tool_call
    reply = { 'output' => { 'message' => { 'role' => 'assistant', 'content' => [
                { 'text' => 'Checking.' },
                { 'toolUse' => { 'toolUseId' => 'tu-1', 'name' => 'read_issue',
                                 'input' => { 'id' => 7 } } }] } },
              'stopReason' => 'tool_use',
              'usage' => { 'inputTokens' => 42, 'outputTokens' => 9 } }

    response = RedmineSensei::Protocols::Bedrock.parse(reply, :model => 'meta.llama3-8b-instruct-v1:0',
                                                              :latency => 120)

    assert_equal 'Checking.', response.content
    assert_equal 'read_issue', response.tool_calls.first['function']['name']
    assert_equal 7, JSON.parse(response.tool_calls.first['function']['arguments'])['id']
    assert_equal 42, response.prompt_tokens
    assert_equal 9, response.completion_tokens
  end

  def test_turning_converse_off_returns_llama_to_the_envelope
    Setting['plugin_redmine_sensei'] = { 'bedrock_converse_tools' => '0' }
    Setting.clear_cache

    bedrock = RedmineSensei::Protocols::Bedrock
    refute bedrock.native_tools?('meta.llama3-8b-instruct-v1:0')
    assert bedrock.emulated_tools?('meta.llama3-8b-instruct-v1:0')
  ensure
    Setting['plugin_redmine_sensei'] = {}
    Setting.clear_cache
  end

  def test_the_bedrock_envelope_can_be_turned_off
    Setting['plugin_redmine_sensei'] = { 'bedrock_envelope_tools' => '0' }
    Setting.clear_cache

    # Titan has nothing but the envelope, so switching it off leaves Titan without
    # tools entirely. Llama keeps them natively through Converse.
    refute RedmineSensei::Protocols::Bedrock.supports_tools?('amazon.titan-text-express-v1')
    assert RedmineSensei::Protocols::Bedrock.supports_tools?('meta.llama3-8b-instruct-v1:0')
    assert RedmineSensei::Protocols::Bedrock.supports_tools?('anthropic.claude-3')
  ensure
    Setting['plugin_redmine_sensei'] = {}
    Setting.clear_cache
  end

  def test_the_prompt_families_get_the_tool_catalogue_in_the_prompt
    tools = [{ 'type' => 'function',
               'function' => { 'name' => 'read_issue', 'description' => 'Read one issue',
                               'parameters' => { 'type' => 'object', 'properties' => {} } } }]
    # Titan, not Llama: Llama goes through Converse and its prompt carries no
    # tool catalogue at all.
    parsed = JSON.parse(RedmineSensei::Protocols::Bedrock.body(
                          [{ :role => 'user', :content => 'look at 42' }],
                          :model => 'amazon.titan-text-express-v1', :temperature => 0.2,
                          :tools => tools
                        ))
    # Titan carries one text blob, so the catalogue goes into inputText.
    assert_includes parsed['inputText'], 'user: look at 42'
    assert_includes parsed['inputText'], '"tool"'
    assert_includes parsed['inputText'], 'read_issue'
  end

  def test_a_json_envelope_becomes_a_normalised_tool_call
    reply = { 'results' => [{ 'outputText' => { 'tool' => 'read_issue',
                                                'arguments' => { 'id' => 42 } }.to_json,
                              'tokenCount' => 3 }] }
    response = RedmineSensei::Protocols::Bedrock.parse(reply, :model => 'amazon.titan-text-express-v1',
                                                              :latency => 1)
    call = response.tool_calls.first
    assert_equal 'read_issue', call['function']['name']
    assert_equal 42, JSON.parse(call['function']['arguments'])['id']
    assert_nil response.content
  end

  def test_plain_text_is_not_mistaken_for_a_tool_call
    reply = { 'generation' => 'I would not call a tool here.' }
    response = RedmineSensei::Protocols::Bedrock.parse(reply, :model => 'meta.llama3-8b-instruct-v1:0',
                                                              :latency => 1)
    assert_nil response.tool_calls
    assert_equal 'I would not call a tool here.', response.content
  end

  def test_bedrock_sends_cohere_tools_in_the_cohere_shape
    tools = [{ 'type' => 'function',
               'function' => { 'name' => 'read_issue', 'description' => 'Read one issue',
                               'parameters' => { 'type' => 'object',
                                                 'properties' => { 'id' => { 'type' => 'integer' } },
                                                 'required' => %w[id] } } }]
    parsed = JSON.parse(RedmineSensei::Protocols::Bedrock.body(
                          [{ :role => 'user', :content => 'x' }],
                          :model => 'cohere.command-r-v1:0', :temperature => 0.1, :tools => tools
                        ))
    tool = parsed['tools'].first
    assert_equal 'read_issue', tool['name']
    assert_equal 'integer', tool['parameter_definitions']['id']['type']
    assert tool['parameter_definitions']['id']['required']
  end

  def test_the_aws_event_stream_decoder_reads_binary_frames
    payload = { 'outputText' => 'hi' }.to_json
    headers = ''
    total = 12 + headers.bytesize + payload.bytesize + 4
    frame = [total, headers.bytesize].pack('NN') + [0].pack('N') + headers + payload + [0].pack('N')

    decoded = RedmineSensei::Protocols.event_stream_payloads(frame)
    assert_equal 1, decoded.size
    assert_equal 'hi', decoded.first['outputText']
    assert_equal ['hi'], RedmineSensei::Protocols::Bedrock.deltas(frame)
  end

  def test_a_base64_wrapped_event_is_unwrapped
    inner = { 'generation' => 'yo' }.to_json
    wrapped = { 'bytes' => Base64.strict_encode64(inner) }.to_json
    total = 12 + wrapped.bytesize + 4
    frame = [total, 0].pack('NN') + [0].pack('N') + wrapped + [0].pack('N')

    assert_equal ['yo'], RedmineSensei::Protocols::Bedrock.deltas(frame)
  end

  def test_bedrock_is_detected_from_its_host
    assert_equal 'bedrock', RedmineSensei::Protocols.detect('https://bedrock-runtime.eu-west-1.amazonaws.com')
  end

  def test_all_six_protocols_are_listed
    assert_equal %w[openai anthropic gemini cohere vertex bedrock], RedmineSensei.protocol_names
  end

end
