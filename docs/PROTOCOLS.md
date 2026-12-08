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
| `vertex` | Gemini's body at `projects/{p}/locations/{l}/publishers/google/models/{model}:generateContent`, OAuth bearer | yes | **no** | no |
| `bedrock` | SigV4-signed `POST /model/{id}/invoke`; families: `anthropic.*`, `amazon.titan*`, `meta.llama*`, `mistral.*`, `cohere.*` | Claude only | **no** | no |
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

**Bedrock tool calling and streaming:** tool calling works on Claude only. The
single-prompt families answer one JSON document, so streaming emits the whole
text once instead of token by token.

Because no embeddings endpoint exists on Anthropic, retrieval and the semantic
context report are reported as unavailable on that protocol instead of failing
at request time. Everything else (chat, streaming, tools, proposals, runs)
works identically on all three.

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
