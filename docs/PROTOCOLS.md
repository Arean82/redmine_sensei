# Protocols

Sensei talks to an LLM through a **protocol adapter**, not through a hardcoded
provider list. A protocol knows one thing: how to turn a conversation into an
HTTP request and how to read the answer back.

## Built in

| Protocol | Wire format | Tool calling | Embeddings | Strict JSON schema |
| --- | --- | --- | --- | --- |
| `openai` | `POST /chat/completions`, `choices[].message.content` | yes | yes | yes |
| `anthropic` | `POST /messages`, `content[].text`, `x-api-key` + `anthropic-version` | yes | **no** | no (tool schema instead) |
| `gemini` | `POST /models/{model}:generateContent`, `candidates[].content.parts[]` | yes | yes | yes |
| `cohere` | `POST /v2/chat`, `message.content[].text` | yes | yes | yes |
| `vertex` | Gemini's body at `.../publishers/google/models/{model}:generateContent`, OAuth bearer; embeddings via `:predict` | yes | yes | no |
| `bedrock` | SigV4-signed `POST /model/{id}/invoke`; families: `anthropic.*`, `amazon.titan*`, `meta.llama*`, `mistral.*`, `cohere.*`; every family streams through the binary event stream | all five | **no** | no |
| `auto` | picks a protocol from the endpoint host | — | — | — |

`auto` is the default. It matches the endpoint host against the registered host
patterns: `api.anthropic.com` → `anthropic`, `generativelanguage.googleapis.com`
→ `gemini`, `*-aiplatform.googleapis.com` → `vertex`, `api.cohere.com` →
`cohere`, `bedrock-runtime.*.amazonaws.com` → `bedrock`. Anything else falls back
to `openai`, which is what OpenAI-compatible gateways (DeepSeek, Ollama, vLLM,
LiteLLM, OpenRouter, Azure proxies, Mistral) expect.

## Credentials per protocol

| Protocol | The API key field holds |
| --- | --- |
| `openai`, `anthropic`, `gemini`, `cohere` | the provider's API key |
| `vertex` | a Google OAuth **access token** (`ya29.…`), not an API key |
| `bedrock` | ignored — AWS credentials come from the settings block or `REDMINE_SENSEI_AWS_*` env vars |

Bedrock reads `aws_region`, `aws_access_key`, `aws_secret_key` and an optional
`aws_session_token`; the secret is encrypted at rest exactly like the provider
key. The region falls back to the `bedrock-runtime.REGION.amazonaws.com` host.

**Bedrock families:** the adapter builds and parses the documented body for each
family — Claude (`anthropic.*`, tool calling, streaming), Titan
(`inputText`/`textGenerationConfig`/`results[].outputText`), Llama
(`prompt`/`max_gen_len`/`generation`), Mistral (`prompt`/`outputs[].text`) and
Cohere (`message`/`text`). An unknown family (for example an image model) is
refused with a `ConfigurationError` rather than sent a body it cannot read.

Both mechanisms are operator-controlled settings: **Bedrock: JSON-envelope tool
calling on Titan, Llama and Mistral** (`bedrock_envelope_tools`) turns the
emulation on or off, and the MCP client exposes its **prefix**, **cache minutes**
and **read-only** flag as settings rather than constants.

**Bedrock tool calling:** Claude and Cohere's command models carry a tool schema
in the request body (`native_tools?`). Titan and Llama take a bare prompt and
Mistral's Bedrock body has no tools field, so those three use a documented JSON
envelope instead (`emulated_tools?`): the prompt lists the tool catalogue and
asks for `{"tool": "<name>", "arguments": {...}}`, and a reply that is exactly
that object is converted into the same normalised tool call the loop already
executes. A plain-text answer is never mistaken for a call. All five families
therefore answer `supports_tools?(model) == true`.

**Bedrock streaming:** all five families stream. The transport is AWS's binary
event stream, not SSE, so `Protocols.event_stream_payloads` decodes the
`[length][headers][payload][crc]` frames and each family's own text key is read
from the payload.

Because no embeddings endpoint exists on Anthropic, retrieval and the semantic
context report are reported as unavailable on that protocol instead of failing
at request time. Everything else (chat, streaming, tools, proposals, runs)
works identically on all three.

## Vertex embeddings

Vertex embeds through `:predict` (`text-embedding-005`, `text-embedding-004`),
not Gemini's `:embedContent`: the request is `{"instances":[{"content": …}]}` and
the vector arrives at `predictions[0].embeddings.values`. Both shapes are read.

## Bedrock tool calling

| Path | Families | Request |
| --- | --- | --- |
| Native body | Claude, Cohere | `tools` in the family's own `invoke` body |
| Converse | Llama, Mistral | `POST /model/{id}/converse`, `toolConfig.tools[].toolSpec{name,description,inputSchema.json}`; reply carries `toolUse{toolUseId,name,input}` |
| JSON envelope | Titan, and Llama/Mistral when Converse is off | Tools listed in the prompt; a reply that is exactly `{"tool":…,"arguments":…}` |

The adapter chooses the path, not the client: `request_target(endpoint, model,
tools, stream:)` returns `/converse` or `/invoke`, and `body` emits the matching
shape. `parse` distinguishes them by the presence of `output.message`, so a
Converse reply and an `invoke` reply never have to be told apart by family alone.

Streaming always uses `invoke-with-response-stream`: Converse streams a different
event shape and no streaming caller here sends tools.

## MCP client

`RedmineSensei::McpClient` consumes another MCP server over streamable HTTP:
`tools/list` discovers, `tools/call` executes, results are joined from their
content blocks. Discovered tools are registered read-only as
`mcp__<toolname>`, cached for ten minutes, and fetched on first use — never at
boot, so a server that is down cannot stop Redmine from starting. Enable it with
**Use an external MCP server** plus a URL and optional bearer token
(`REDMINE_SENSEI_MCP_URL` / `REDMINE_SENSEI_MCP_TOKEN` take precedence).

## Registering another protocol

A provider that ships a wire format we do not implement needs a registration, not
a change to this plugin. From another plugin's `init.rb`:

```ruby
RedmineSensei.register_protocol('myprovider', MyProviderAdapter)
RedmineSensei.register_protocol_host('api.myprovider.example', 'myprovider')
```

An adapter is any object (module, class, instance) that answers every method in
`RedmineSensei::Protocols::REQUIRED_METHODS`:

| Method | Returns |
| --- | --- |
| `url(endpoint, model)` | full request URL |
| `headers(api_key, endpoint)` | request headers |
| `body(messages, model:, temperature:, max_tokens:, tools:, schema:)` | request body as a JSON-ready String or Hash |
| `parse(raw, model:, latency:)` | `RedmineSensei::LlmClient::Response` |
| `no_content?(response)` | true when the reply carried no text |
| `deltas(raw)` | array of streamed text fragments |
| `models_url(endpoint)` | catalogue URL |
| `parse_models(raw)` | array of model ids |
| `supports_tools?` | boolean |
| `supports_embeddings?` | boolean |
| `supports_schema?` | boolean |

`register_protocol` validates this list up front and raises
`RedmineSensei::Protocols::InvalidProtocol` when a method is missing, so a broken
adapter fails at load time rather than mid-conversation. Built-in names are
reserved; registering `openai`, `anthropic`, `gemini` or `auto` is refused.

Registered protocols appear in **Administration → Plugins → Redmine Sensei →
Protocol** automatically, and their name is looked up as
`sensei.protocol.<name>` in the locale files, falling back to the raw name.

`RedmineSensei.reset_protocols!` (called from `init.rb`) drops contributed
adapters and hosts so a reload starts clean.
