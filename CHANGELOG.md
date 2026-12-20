# Changelog

All notable changes to this plugin are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and the project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html):

- **MAJOR** — a change an existing installation has to migrate for, or a break
  in the REST API or the stored data.
- **MINOR** — new functionality that is backwards compatible (new rule fields,
  new settings, new endpoints, new rake tasks).
- **PATCH** — fixes and internal changes with no new functionality.

`RedmineSensei::VERSION` in `lib/redmine_sensei.rb` is the single source of
truth: `init.rb` passes it to `Redmine::Plugin.register`, so the version shown
in *Administration → Plugins* is always this one. A release bumps that constant,
adds a section here, and updates the version line in the README — in the same
commit.

## [1.6.1] - 2026-12-20

### Added
- **Add MCP clients repeater.** The **Administration → MCP servers** page gained
  an **Add MCP clients** card: **Add MCP client** appends a row (name, URL, token,
  prefix), as many as needed, and **Save MCP clients** creates them all in one
  request (`POST /sensei_mcp_servers/bulk`). Name and prefix are derived from the
  URL when empty, blank rows are skipped, and each row is validated on its own so
  one bad row cannot block the valid ones. `SenseiMcpServer` now requires a unique
  prefix — two servers sharing one would overwrite each other's tool names in the
  registry — and a second XML import of the same document gets a numbered prefix.
- **Import an MCP server from an XML file.** The **Administration → MCP
  servers** page gained an **Import from an XML file** card. Selecting a file
  another plugin exports (`<agile-mcp version="1">`, or any
  `<…-mcp version="1">` with `<server><endpoint>` and `<auth><token>`) offers
  **Preview** — the name, URL, prefix and a masked token, nothing stored — and
  **Create server**, which saves a `SenseiMcpServer` row with the token encrypted.
  The name comes from the root element, the prefix from its first part, and a
  repeated import gets a numbered name and prefix. A DOCTYPE/ENTITY is refused and
  the parse is strict without network access; an OAuth-only document is refused.
- **Auto-generated server-mode MCP settings and an XML download.** On the MCP
  tab, **Auto-generate MCP settings** fills `mcp_server_token` and ticks
  `mcp_enabled` and `mcp_chat_enabled`; Apply saves. The generated bearer token
  is stored encrypted, accepted by `POST /sensei_mcp`, and scoped to `ai_chat`
  only: the proposal tools and attachment resources refuse it, and `initialize`
  no longer advertises `resources` to a server-token caller. The token field
  is a password field, and the XML is sent with `Cache-Control: no-store`.
  **Download settings as XML** sends `sensei_mcp_settings.xml` (endpoint,
  switches, instructions, token, model and limits) so another plugin can be
  configured from the file; the download is refused until a token has been
  generated and saved.
- **AI chat over MCP, behind its own switch.** The MCP endpoint gained a fifth
  tool, `ai_chat`, which returns a plain completion (`{text, model}`). It is only
  listed and callable while `mcp_chat_enabled` is on, requires
  `use_sensei_chat`, counts against `user_daily_call_limit` like the Ask panel,
  and uses the configured model and `max_output_tokens`. Provider errors come
  back as a JSON-RPC error rather than an internal one.

### Changed
- **The plugin settings page is split into six tabs** — General, Provider,
  Behaviour, Retrieval, MCP, and Budget and retention — instead of one column of
  about forty-five fields. The tab is in the URL (`?tab=provider`), so a link can
  open a particular panel. Every panel is rendered and submitted on save: Redmine
  replaces the whole settings hash (`SettingsController#plugin`), so a field that
  is not posted would be reset to its default. Nothing on the page is `disabled`
  for that reason.
- While **Enable Sensei** is off, only the **General** tab is offered; the other
  five appear after it is enabled and saved. Their panels stay in the DOM, hidden,
  so a save cannot reset them.
- With Sensei on but the endpoint or model empty, a warning above the tabs links to
  the Provider tab. A notice, not a lock — a half-configured instance stays
  editable.
- **Bulk revert.** The proposals screen could approve or reject a selection but
  not undo one. `revert` is now a third bulk operation and goes through the same
  `Applier#revert!` guard, so a proposal whose issue has changed since the write is
  still refused individually rather than corrupting the batch.
- **Several external MCP servers, from the settings form.** The MCP tab gained an
  optional JSON list (`mcp_client_servers`) for installations that cannot use the
  admin page. It is **added to** the servers on the MCP servers page, not a
  replacement, and each entry is validated on its own: one bad entry is logged and
  skipped, unparsable JSON is ignored with a warning, and an entry with `enabled`
  `false` is not used. Nothing in the list is consumed while the client switch is
  off. The bearer token of each entry is encrypted on save.
- The demo script now seeds two external MCP servers so the servers page shows a
  real list in screenshots; both are disabled and both are removed by `remove`.

- **Prompt archive, opt-in.** `store_prompts` stores the exact message list sent to
  the provider on the run row, capped at 64 000 characters and shown collapsed on
  the runs screen, so an auditor can answer "what was sent" without a log dive. Off
  by default: it is the largest and most sensitive column the plugin writes. Prune
  deletes it with the run.
- **Per-project budget.** `sensei_project_budgets` adds a daily ceiling between the
  plugin and per-rule ones, managed at **Project menu → Sensei budget** under a new
  `manage_sensei_budget` permission, with today's usage shown from the same rows the
  gate counts. `sensei_runs` gains `project_id` so a project-target run is counted
  too. Limits are checked narrowest-first and the skip message names the ceiling
  that stopped the run.
- **Text attachments in the retrieval index.** `.txt`, `.text`, `.md`, `.markdown`,
  `.csv`, `.log`, `.json`, `.yml` and `.yaml` bodies up to 20 kB are embedded as a
  new `attachment` kind. A PDF, DOCX or image is skipped rather than sent as bytes,
  because the plugin adds no parser.

- **Native tool calling on Llama and Mistral via Bedrock Converse.** Tool requests
  for those two families now go to `/model/{id}/converse` with a standard
  `toolConfig.tools[].toolSpec`, and `toolUse` blocks come back normalised into the
  same call shape the loop already executes — no prompt-bending, no reply parsing.
  `bedrock_converse_tools` (on by default) controls it; a model id that rejects
  `toolConfig` falls back to the envelope. Titan keeps the envelope because AWS
  offers no tool use for Titan Text at all. Streaming is unchanged: it keeps
  `invoke-with-response-stream`, since Converse streams a different event shape and
  no streaming surface here sends tools.
- The client asks the adapter for its path (`request_target`) instead of assuming
  one URL per protocol.

### Fixed
- The settings partial had a stray `</p>` after the MCP-client fieldset, which
  closed an element that was never opened.
- The additional-server field shipped with a hardcoded English label and hint;
  both are locale keys now.
- `scheduled_batch_limit` and `mcp_instructions` were read by the code but had no
  control anywhere in the UI, so the manual had to describe console-only settings.
  Both have fields now: the sweep limit on the Budget tab, the client instructions
  on the MCP tab.
- The Bedrock JSON-envelope switch now follows the protocol select like the AWS
  credentials block already did; before, it stayed visible for every provider.

## [1.6.0] - 2026-12-07

The AI-first release: two modes, an Ask panel, retrieval, skills and read-only
tools, and per-project enablement with a per-user quota. The boundary does not
move — nothing in the new surfaces writes to an issue. Release notes:
`docs/release-notes/1.6.0.md`.

### Added
- **Protocol registry.** `RedmineSensei.register_protocol` /
  `register_protocol_host` let another plugin add a wire format without forking
  Sensei; contributed names appear in the Protocol setting. Adapters are
  validated against `Protocols::REQUIRED_METHODS` at registration.
- **Three more native protocols.** Cohere (`/v2/chat`), Google Vertex AI (Gemini's
  body with an OAuth bearer token and the publisher path) and AWS Bedrock
  (SigV4-signed `/model/{id}/invoke`) covering the Claude, Titan, Llama, Mistral
  and Cohere families; tool calling and streaming on Claude only. Bedrock credentials have
  their own settings block and are encrypted at rest; `REDMINE_SENSEI_AWS_*`
  environment variables take precedence.
- `docs/PROTOCOLS.md` documents the adapter contract and all six built-ins.

- **MCP client.** `RedmineSensei::McpClient` consumes an external MCP server
  (streamable HTTP), registers its tools read-only as `mcp__<tool>`, caches them
  for ten minutes and fetches on first use only.
- **Vertex embeddings** through `:predict`, so retrieval works on Vertex.
- **Bedrock streaming for every family** through a binary event-stream decoder,
  and **tool calling on Cohere** as well as Claude.
- **Tool calling on Titan, Llama and Mistral on Bedrock** through a JSON envelope
  in the prompt, parsed back into a normalised tool call, so all five families
  answer `supports_tools?(model) == true`.

- **Settings instead of constants.** MCP client prefix, cache lifetime and the
  read-only registration flag are settings; the Bedrock JSON-envelope tool mode
  has its own toggle (`bedrock_envelope_tools`). Native Claude/Cohere tool support
  is unaffected by the toggle.

### Fixed
- The AWS credentials block in the settings page is hidden unless the protocol is
  Bedrock or auto, instead of being shown for every provider.
- Nine tests in `test/functional/sensei_admin_test.rb` had been sitting outside
  their class and never ran; the class is closed at the right place again, so
  they execute (541 runs, up from 532).

### Verified
- Full suite on Redmine 7.0.3 / Rails 8.1.4 under Ruby 3.3.8, 3.4.8 and 4.0.1:
  648 runs, 1793 assertions, 0 failures, 0 errors, 0 skips.

### Added

- **Mode setting** (slice 1 of the AI-first work). `enabled` stays the on/off
  switch; a new `mode` setting beside it offers `default` (today's behaviour) and
  `ai_first`. The mode is normalised on read, so an unknown or missing value is
  always `default` and an upgraded installation never lands in an undefined
  state.
- Predicates `default_mode?`, `ai_first?`, `skills?`, `chat?`, `retrieval?` and
  `global_surface?`. The capability predicates return false while the components
  behind them are unbuilt, so selecting AI-first today changes nothing and cannot
  expose half a feature.
- A `mode_changed` audit entry, written only when the stored value actually
  changes, with the previous and new mode and the actor. Redmine gives plugins no
  callback on the generic settings action, so this is observed by prepending
  `RedmineSensei::SettingsPatch` to `SettingsController`; an audit failure is
  logged and never costs the administrator their save.
- The mode row is hidden while the plugin is disabled, and the layout hook now
  asks `global_surface?` before emitting assets, so switching back from AI-first
  stops shipping the assistant asset rather than merely hiding the assistant.
- **Admin governance** (slice 7). A new `use_sensei_chat` project permission
  gates the Ask panel and skill invocation separately from the review
  permissions, so a project can allow governed automation without letting anyone
  talk to the assistant. `sensei_skill_projects` decides per project which skills
  are available, with no row meaning "not enabled".
- **Test invoke** on the Skills screen runs one skill against one issue and shows
  what was accepted, what the policy dropped and what it refused. It stores
  nothing, so pressing the button cannot create review work.
- **Per-user cost.** `sensei_usages` counts calls and tokens per person per day;
  `user_daily_call_limit` caps assistant questions per user, and the runs screen
  lists today's usage. Chat spend follows people, not rules, so the per-rule
  budget could not answer that question.
- **Ask panel** (slice 6), project-scoped by decision: `GET /projects/:id/sensei_chat`
  in a project menu entry, available in AI-first only. The panel keeps one
  conversation per user per project in `sensei_chats` and `sensei_chat_messages`,
  answers from records the asking user may read, and lists every citation with
  its score.
- **Streaming**: `LlmClient#chat_stream` reads server-sent events and yields each
  content delta; the parser is a class method so it is tested without a socket. A
  provider that does not stream still returns the whole answer.
- **A change suggested in chat is a proposal, never a write.** The reply may carry
  a `proposal` object; it goes through `Policy` against an enabled rule of the
  project and, if anything survives, becomes an ordinary pending proposal with a
  `proposed` audit entry marked `source: chat`. A field outside the rule's
  whitelist is dropped, and nothing reaches the issue until a reviewer approves.
- **Retrieval** (slice 5). `RedmineSensei::Retriever` indexes issues, their
  comments and wiki pages of one project into `sensei_index_entries` as JSON
  vectors — no database extension — and answers ask-style queries by cosine
  similarity. Results are filtered by what the asking user may see *before* any
  comparison, so a private issue can never surface, not even as a score.
  Indexing is explicit (`rake redmine_sensei:index PROJECT=…`) because it costs
  provider calls; searching is available as `rake redmine_sensei:search Q=…` and
  at `GET /projects/:id/sensei_search` in HTML and JSON.
- **Bounded tool loop** (slice 4). A rule may now name read-only tools; the
  analysis becomes a multi-turn conversation in which the model asks for data and
  the plugin answers. The loop is bounded three ways — `max_tool_calls` per
  analysis (0 disables it), `tool_timeout` seconds per call, and every provider
  turn counts toward the same daily budget — and each invocation is recorded on
  the run as name, arguments, duration and result size, never the result body.
- **Six read-only tools**: `search_issues`, `read_issue`, `list_versions`,
  `assignable_users`, `read_wiki_page` and `find_related` (reusing the embedder).
  All of them answer as the rule's author, so a tool cannot surface an issue, a
  comment or a wiki page that person may not read. There are deliberately no write
  tools: a tool returns data, and writes still go through `Applier` after a human
  approves.
- **Skill registry** (slice 3). `RedmineSensei.register_skill` lets any plugin
  register a capability; `RedmineSensei.skill`, `skill?` and `registered_skills`
  read it back. Registration is validated and fails loudly: an empty key, a
  duplicate key, an unknown kind or a tool that no installed plugin defines all
  raise at registration rather than at analysis time. Skills are frozen once
  registered, and `reset_skills!` runs from `init.rb` so a development reload
  rebuilds the registry instead of colliding with a stale copy.
- **Database-defined skills.** `sensei_skills` plus an admin screen at
  Administration → Sensei skills, listing the skills provided by plugins
  read-only and letting an administrator create, edit and delete their own. A
  database skill cannot shadow a code skill, and its tools are validated against
  the same registry.
- `RedmineSensei::Tools` — the name registry a skill is validated against. Slice 3
  defines the registry and no tools; the read-only tools arrive in slice 4.
- **Skill schema** (slice 2). `sensei_rules` gains `kind` (`field_edit`, `note`,
  `report`, `classification`, defaulting to `field_edit`), `skill_key`, `version`,
  `tools_payload` and `inputs_payload`; `sensei_proposals` gains `output_kind`
  and `output_payload` so a proposal can carry something other than a field map.
  Every column is additive and defaulted, so existing rules and proposals keep
  their meaning, and nothing in the pipeline reads the new columns yet.
- **Safety invariants** (slice 8). `test/unit/safety_invariants_test.rb` holds one
  test per promise the AI-first design makes, numbered 43–50 in
  `docs/ARCHITECTURE.md`: a skill cannot widen its rule's field whitelist, no
  AI-first surface writes to an issue, a tool cannot read past the identity the
  run belongs to, an unknown or writing tool is refused, Default mode cannot
  reach an AI-first surface or emit its assets, Sensei never mounts on another
  plugin's hook, retrieval never crosses the project boundary, and record content
  is sent as data rather than instructions. The invariants section of the
  architecture document and the README safety table list each one with the test
  that asserts it.

- **Documentation and release** (slice 9). A **Modes** section and a mode table in
  the README, a new `docs/SKILLS.md` covering the skill schema, the
  tool registry and how to register a skill from another plugin, per-mode sections
  in the user manual (the manual was later rebuilt as an enterprise edition, see
  below), a rewritten `docs/API.md` with the search and Ask endpoints,
  an architecture update for the seven new tables and the assistant flow, and
  `docs/release-notes/1.6.0.md`.
- **Per-project skill enablement** (slice 7, completed). `sensei_skill_projects`
  now has a writer: the project count on the skills screen links to a checkbox
  list, the selection is replaced as a whole, and `SkillRunner` refuses a skill
  that has not been enabled for the issue's project. Before this, the table could
  only be filled from the console.

- **Streaming answers** (slice 6, follow-up). `POST
  /projects/:project_id/sensei_chat/stream` answers with server-sent events:
  `delta` per piece of answer text, then one `done` carrying the stored answer,
  its citations and any proposal, or `error`. Only the text of the `answer` field
  is streamed — `AnswerExtractor` walks the reply once and decodes escapes, so the
  panel never shows JSON scaffolding — and `JsonReader` still parses the finished
  body, so this is presentation only. The panel streams through `fetch` and falls
  back to the plain form when the browser cannot read a stream; `X-Accel-Buffering:
  no` keeps nginx from buffering the body.

- **Encrypted API key at rest.** Saving the settings page now encrypts the provider
  key before it is written, with `ActiveSupport::MessageEncryptor` keyed from
  `secret_key_base`, stored with an `enc:` prefix. Every reader decrypts —
  `RedmineSensei.api_key`, `LlmClient`, `ModelCatalog` and `Embedder` — so an
  encrypted blob is never sent as a bearer token. `REDMINE_SENSEI_API_KEY` still
  wins when set, and the settings page shows the plain key rather than the
  ciphertext. This protects a leaked database dump; it does not protect a
  compromised server, and `docs/SECURITY.md` says so.
- **MCP attachment resources.** `resources/list` now returns metadata (URI, name,
  size, MIME type) for attachments of issues the caller may read, capped at 100,
  and never the bytes. `sensei://issues/<issue>/attachments/<id>` URIs are parsed
  deterministically, reads are capped at 5 MiB, and a missing file answers `-32602`
  instead of `-32603`.

- **Project rules.** A rule now declares `target_type`: `issue` (the default, and
  what every existing rule stays) or `project`. A project rule proposes the
  project's name, description and **project custom fields**, addressed as
  `pcf_<id>` so a project field id can never be confused with an issue field id.
  `Policy` resolves the target from the rule; `Applier` branches on the proposal's
  own `target_type` and writes through `Project#safe_attributes`, gated on
  `edit_project`, with the same stale check, audit entry and revert as an issue.
  Project writes never auto-apply. New migration adds `target_type` to
  `sensei_rules` and `sensei_proposals`, both defaulted to `issue`.
- **Project health report** at `GET /projects/:project_id/sensei_report`, in the
  project menu and as JSON. Open, overdue and stale issues, hours logged and
  comment activity for a window of 1–90 days, with a model-written summary and a
  deterministic fallback. New `view_sensei_reports` permission; gated on AI-first
  mode and metered per user.
- **Inline completion** on the issue description, mounted inside the issue form
  rather than on a global hook. Tab accepts, Shift/Ctrl/Alt+Tab are untouched,
  and the endpoint requires `use_sensei_chat` on a real project and records each
  call in `sensei_usages`.

- **A rule can be bound to a skill from the form.** `kind` and `skill_key` are
  permitted and rendered as selects. A bound skill supplies the instruction and
  its tools; the rule keeps its own field whitelist and target, so a shared skill
  cannot widen what any one rule may write. The binding is validated only when it
  is set or changed, so a rule whose skill came from a removed plugin stays
  editable.
- **Inline completion on the wiki editor.** Emitted from the head hook scoped to
  `wiki#edit`, because this Redmine has no callable wiki form hook of its own.
- **`docs/USER_MANUAL.md` rebuilt as an enterprise edition** — 43 chapters in six
  parts plus three appendices, with document control and revision history. New
  material: requirements and compatibility, installation, upgrade/rollback and
  uninstall, the provider and protocol chapter (six formats, credentials, the five
  Bedrock families, JSON-envelope tool calling), a settings reference covering
  every key in `DEFAULT_SETTINGS` including the two with no form field
  (`scheduled_batch_limit`, `mcp_instructions`), modes, model routing and
  second-pass review, auto-apply and the confidence floor, multi-agent analysis,
  embeddings and vector stores, the MCP endpoint with OAuth2 and the MCP client,
  security and data egress, an operations runbook, an FAQ, known limitations and
  support/versioning. Every internal link and anchor is verified.

- **Native Claude and native Gemini.** The client now speaks three wire formats
  through `RedmineSensei::Protocols`: OpenAI-compatible (unchanged), Anthropic
  (`POST {base}/messages`, `x-api-key`, `anthropic-version`, hoisted `system`,
  required `max_tokens`, `tool_use`/`tool_result` blocks) and Gemini
  (`POST {base}/models/{model}:generateContent`, `x-goog-api-key`,
  `systemInstruction`, `functionCall`/`functionResponse`,
  `responseMimeType`). A new **Protocol** setting defaults to `auto` and detects
  from the endpoint host; `max_output_tokens` was added because Anthropic requires
  it. Tool calls are normalised to one shape, so the tool loop, skills, preview and
  apply paths are unchanged. Anthropic has no embeddings endpoint, so retrieval and
  semantic context report unavailable on that protocol instead of failing per
  request. This closes a requirement gap: the earlier build spoke only the OpenAI
  format, which silently narrowed "any provider" to "any provider with an
  OpenAI-compatible endpoint".

### Changed

- Skill **test invocation is now declared administrator-only**, which is what the
  controller always enforced. `use_sensei_chat` no longer lists
  `sensei_skills: [:invoke]`: its only entry point is the admin skills screen, it
  renders that layout, and it sends an arbitrary issue's text to the provider, so
  a member holding the chat permission must not reach it. The declaration and the
  `before_action` now agree.

### Fixed

- `SenseiProjectTargetTest` depended on the global skill/tool registries being in a
  particular state, so `test_a_bound_skill_supplies_the_instruction_and_its_tools`
  raised `UnknownTool: unknown tool(s) ["read_issue"]; known tools: []` when that
  file ran after another file had reset them — red on `7.0-stable / Ruby 3.4`,
  seed 38274. The class now resets and re-registers the shipped tools in `setup`,
  so it no longer depends on test order.
- `list_proposals` over MCP filtered by `allowed_to?` **after** fetching the newest
  100 proposals, so a caller belonging to only some projects received fewer rows
  than the cap — or none — and every row cost a permission check plus an N+1 on
  `issue.project` that `summarize` never reads. The project scope is now applied in
  SQL before the limit, and the cap is a named constant.
- The project health report used Redmine's generic `authorize` with no permission
  mapped to `sensei_reports#show`, so **every** request was refused, administrators
  included. It now has its own `view_sensei_reports` permission.
- Inline completion had no permission check, no project scope and no metering: any
  logged-in user could drive the provider with unlimited calls. It now requires
  `use_sensei_chat` on the project, only runs in AI-first mode, and every call is
  recorded against `user_daily_call_limit`.
- Inline completion was mounted on `view_layouts_base_body_bottom` — the hook
  `redmine_ai_assistant` owns, and the one safety invariant 48 forbids — so its
  script shipped on every page. It now renders from `view_issues_form_details_bottom`.
- The Ask panel was gated on `view_sensei_proposals` in addition to its own
  permission, so a role holding `use_sensei_chat` could open the project menu
  entry and then be refused. It now checks exactly the permission declared for
  its two actions, and the cross-links it shows are still gated one by one.
- Retrieval search was reachable in Default mode. It is an AI-first surface and now
  refuses there, like the Ask panel.
- `SenseiSkillsControllerTest` reopened `SkillRunner#initialize` to inject a fake
  client and restored it in `ensure`. The restore depended on the alias still
  existing, so a later run could see the override; the test now stubs
  `LlmClient.new` instead and leaves the class untouched.

## [1.5.0] - 2026-12-07

### Added

- **Per-field confidence.** The model now returns a 0–1 confidence for every
  field it proposes. It is stored as percentages, shown next to each change, and
  the pending queue is ordered by the lowest one, so the most doubtful proposal
  is reviewed first. `min_confidence` is an indexed column, so the ordering is
  done in SQL rather than after pagination.
- **Second-pass review** (`self_critique`, off by default). A second call asks the
  model which of its own changes it still defends and drops the rest before a
  person sees them. It fails open: if the second call errors or returns
  something unparseable, the original answer is kept, because `Policy` has
  already validated it.
- **Model routing and fallback.** `model_fast` is used for classification rules —
  those whose whitelist contains only `tracker_id`, `category_id` and
  `priority_id` — and ignored for rules that write text. `model_fallback` is tried
  once when the first model throttles, refuses, or the connection fails; a
  configuration error is never retried with a second model. The run records which
  model answered.
- **Auto-apply confidence floor.** `auto_apply_min_confidence` refuses auto-apply
  when the proposal's lowest confidence is below the threshold and records
  `auto_apply_deferred` in the audit trail. The proposal waits for a person.
- **Classification fields.** `category_id` joins the addressable fields, validated
  against the issue's own project categories, with the project's categories sent
  in the prompt as a reference list.

- **Learn from past decisions.** Each rule's rejected proposals are sent back as
  negative examples with the reviewer's reason code attached, and its accepted
  proposals as positive ones. This is the only feedback signal the plugin
  collects that a model can use, and it improves output without editing the
  instruction. `learn_from_feedback` switches it off; `feedback_example_limit`
  caps how many of each kind are pasted in.
- **Structured output per rule.** The request now carries a JSON Schema built
  from the rule: known keys only, integers for id fields, and enums for the
  priorities, trackers, statuses, assignees, categories and custom-field values
  that exist right now. Providers that do not implement structured outputs
  reject it and the client degrades — schema, then `json_object`, then no format
  at all — so nothing breaks. `Policy` still validates every value.

- **Semantic context** (off by default). With an embedding model configured, the
  issue is embedded and compared with up to 500 issues of the same project:
  neighbours above the threshold are pasted into the prompt and shown on the
  proposal as possible duplicates, with their score. Vectors are cached in the
  new `sensei_embeddings` table as JSON, so no database extension is required,
  and every failure path degrades to no semantic context.
- **Evaluation harness.** `rake redmine_sensei:evaluate` replays recorded model
  answers from `test/fixtures/evaluation/cases.yml` through the real pipeline —
  prompt, policy, duplicate check, confidence, second pass — and reports per-case
  pass/fail. CI runs it after the test suite, so a change that silently alters
  behaviour fails before release.

### Changed

- The system prompt asks for three keys instead of two: `changes`, `rationale`
  and `confidence`.
- The proposals REST payload now carries `confidence` and `min_confidence`.

## [1.4.2] - 2026-12-07

### Added

- **User manual**: `docs/USER_MANUAL.md` — role-based walkthrough covering
  settings, every rule field, the review and revert workflow, bulk review, runs
  and decisions, scheduling, budgets, custom fields, dry run, permissions, API
  and MCP access, the rake tasks, a troubleshooting table and a glossary.
- **Plugin assets**: the stylesheet and behaviour layer are now loaded through a
  `view_layouts_base_html_head` hook, gated to the Sensei screens, the issue page
  and the plugin settings page. The JavaScript adds a bulk selector with an
  indeterminate master checkbox, a live selected count, a submit that stays
  disabled until something is selected, and auto-submitting status filters.

### Changed

- Every screen now uses Redmine's own layout: `box tabular` for the rule form,
  the plugin settings and the proposal attributes, and `table.list` for the
  proposals, rules and runs indexes. The bespoke card and grid layer is gone.

### Fixed

- **The plugin stylesheet was never loaded.** `assets/stylesheets/redmine_sensei.css`
  shipped but nothing registered it, so every Sensei screen rendered with
  Redmine's bare tables and no status styling.

## [1.4.1] - 2026-12-07

### Added

- **MCP endpoint** (off by default): JSON-RPC 2.0 at `POST /sensei_mcp` with
  four tools — `list_proposals`, `get_proposal`, `approve_proposal`,
  `reject_proposal` — using Redmine API keys and the same project permissions as
  the UI. Anonymous callers are refused with JSON, not a login redirect.
- **Translation tooling**: `RedmineSensei::LocaleReport` and
  `rake redmine_sensei:locales LOCALE=<code> VERBOSE=1` report which keys a
  locale still misses. English remains the only shipped locale, deliberately.
- **Assignee documentation**: rules may target groups when Redmine's group
  assignment setting is on; the policy validates against
  `Project#assignable_users`.
- **Rejection reason in the REST payload**: `proposal_json` now returns
  `rejection_reason` — the five-code value after a rejection and `null`
  otherwise — so a client no longer has to parse the audit entries to read it.
- **Repository packaging**: `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, a root
  `SECURITY.md` (pointing at `docs/SECURITY.md` rather than duplicating it),
  issue and pull-request templates under `.github/`, a CI status badge, and
  `docs/release-notes/1.5.0.md` as the published release body.

### Changed

- Rake tasks consolidated into the single `lib/tasks/redmine_sensei.rake`;
  `lib/tasks/sensei.rake` is gone. Task names are unchanged.

### Fixed

- Installation, upgrade and uninstall instructions now use the commands that
  were actually run and verified: `bin/bundle` and `bin/rails` from the Redmine
  root, `RAILS_ENV=…` first, one migrate per environment.
- Documented the development-environment failure
  (`Gem::LoadError: listen is not part of the bundle`) that aborts
  `RAILS_ENV=development` when the bundle excludes the development group, with
  the fix and its revert.
- `docs/ARCHITECTURE.md` now matches the schema: the four budget and scheduling
  columns on `sensei_rules`, `rejection_reason` on `sensei_proposals`,
  `details_payload` on `sensei_runs`, `issue_scheduled` in the trigger list, and
  the `ScheduledSweepJob`, `LocaleReport` and `SenseiMcpController` components.
- Removed a stale feature bullet that described the old `STALE_DAYS`/`LIMIT`
  triage task, and a `$REDMINE_HOME` placeholder left in the uninstall block.
- The Verify snippet prints the version and the four new columns without
  relying on a regular expression.
- CI no longer tests Ruby 3.2, which reached end-of-life on 2026-04-01. The
  matrix is now an explicit list of valid pairs: 6.1 × {3.3, 3.4} and
  7.0 × {3.3, 3.4, 4.0}, matching each branch's own `ruby` pin
  (`6.1-stable` is `< 3.5.0`, `7.0-stable` is `< 4.1.0`).
- CI database step no longer copies Redmine's MySQL-first
  `database.yml.example`, whose `variables: transaction_isolation
  "READ-COMMITTED"` PostgreSQL rejects with
  `PG::InvalidParameterValue`. The file is written from scratch instead.
- The proposals controller test no longer calls `assigns`, which Rails extracted
  into `rails-controller-testing` — a gem Redmine does not bundle, so the test
  passed on a machine that happened to have it and failed in CI. It now asserts
  the rendered row with `assert_select`.
- The README Testing section documents the two things that break a local run and
  not a CI run: a bundle that excludes the `test` group (so `mocha` cannot load)
  and a `db/schema.rb` that enables `pgroonga`, which a non-superuser role cannot
  create. Both now have the commands that fix them.

## [1.4.0] - 2026-12-07

### Added

- **Rejection reasons.** A rejection stores one of `wrong_value`, `bad_wording`,
  `hallucinated`, `not_needed`, `other` beside the free-text note, on the single
  and bulk paths and over the API. The rules page aggregates the reasons for the
  last 30 days; `redmine_sensei:stats` prints them.
- **Locale verification.** A test parses `en.yml`, rejects duplicate keys and
  fails when a literal `l(...)`/`I18n.t(...)` key used in the code is undefined;
  a second test walks every status, event, field, rejection reason, decision and
  audit action to prove their labels exist.
- `label_sensei_field` and `label_sensei_enabled_state`, which had been borrowed
  from keys Redmine does not define.

### Changed

- Bulk error messages are locale keys instead of English literals.

## [1.3.0] - 2026-12-07

### Added

- **Scheduled trigger.** A rule can use `issue_scheduled`: `ScheduledSweepJob`
  analyses issues that have not moved in `stale_days`, at most once per
  `cooldown_days` per issue. Cron entry point `redmine_sensei:triage`, plus a
  **Run scheduled sweep now** button on the rules page. The sweep honours
  visibility for the rule's author, the Sensei module, budgets and the batch cap
  (`scheduled_batch_limit`, or `LIMIT`).
- **Before/after view.** The proposal table shows the value recorded when the
  proposal was made beside the proposed one, so a reviewer does not have to open
  the issue in another tab.
- **Per-field policy feedback.** A run stores which field was dropped or refused
  and why; the runs page renders it as a small table instead of one joined
  string.
- **Deduplication.** The same rule proposing the same values again is skipped and
  recorded as a duplicate of the existing proposal, instead of queueing a second
  copy.
- **CI.** `.github/workflows/ci.yml` runs the suite on Redmine 6.1 and 7.0 with
  Ruby 3.2 and 3.3 against PostgreSQL.

### Changed

- `redmine_sensei:triage` queues the sweep instead of queuing one job per issue.
  `LIMIT` now caps analyses per sweep rather than issues queued.

## [1.2.0] - 2026-12-07

### Added

- **Custom fields.** A rule can allow any issue custom field with `cf_<id>`.
  Values are normalised and validated with the field's own format (list,
  enumeration, int, float, date, bool, multi-value), the current value and the
  possible values are sent to the model, the rule form lists them as checkboxes,
  and review renders them the way Redmine does. A custom field deleted after a
  rule was written is dropped instead of breaking every write.
- **Bulk review.** Checkbox per pending proposal plus one action, with an
  optional API form (`POST /sensei_proposals/bulk.json`). Every proposal is
  authorised and applied individually, so one stale item is reported rather than
  aborting the batch.
- **Budgets.** Daily call and token limits, plugin-wide and per rule, counted
  from `sensei_runs`. A rule limit is counted for that rule alone; 0 falls back
  to the plugin setting, where 0 means unlimited. Analysis is skipped with the
  reason recorded on the run.

## [1.1.0] - 2026-12-07

### Added

- **Model detection.** The settings page reads the provider's `GET /models`
  endpoint and offers the result as autocomplete, so model names are not
  maintained by hand. Cached for an hour; a failed refresh keeps the previous
  list. Also available as `GET /sensei_models.json` and
  `rake redmine_sensei:models`.
- **Prune now** button on the settings page, with the last-prune time beside it,
  for installations that should not need a shell for retention.
- `redmine_sensei:triage` queues analysis for issues that have not moved in
  `STALE_DAYS` days, and `?async=1` queues a manual analysis instead of running
  it inline. Both run every enabled rule of the project, whatever its trigger.
- Settings for **Additional system instructions**, **Dry run**, and **Recent
  comments in the prompt** (`max_prompt_journals`, default 5).
- `RedmineSensei.register_context_provider` / `reset_context_providers!` so
  another plugin can contribute a section to the prompt; a failing provider is
  logged and skipped rather than failing the analysis.

### Changed

- Comments and neighbouring issues in the prompt are filtered with
  `Journal.visible` / `Issue.visible` for the rule's author, so private issues
  and private notes are never sent to the provider.
- **Dry run** now blocks every write, including an approval, not only
  auto-apply. Revert stays available. The REST API answers `403` with the
  reason.
- A proposal can be rejected without edit permission on its issue: rejecting
  writes nothing, and a read-only issue would otherwise leave the proposal
  pending forever.
- The provider client sends `response_format: json_object` and retries once
  without it when a provider rejects the field (Anthropic's compatibility layer
  answers `400`).

### Fixed

- `redmine_sensei:triage` and `?async=1` queued the events `scheduled` and
  `manual`, which no rule could match because triggers are stored as
  `issue_created` / `issue_updated`: both paths ran and did nothing.
- **Prune now** was a `button_to` inside Redmine's settings form, producing a
  nested form; the browser dropped it and submitted the settings form instead.
  It is a `method: :post` link again.
- Neighbouring issues and comments in the prompt ignored record visibility,
  which could send a private subject or a private note to the provider.
- The security documentation claimed journals, attachments and other issues were
  never sent, which stopped being true once the prompt was enriched.

## [1.0.0] - 2026-12-04

### Added

- Rules per project (or global) triggered by issue creation or governed updates.
- OpenAI-compatible provider client with one retry on 429/5xx and a configurable
  timeout.
- Deterministic policy: field whitelist, id/value validation against Redmine
  data, no-op removal.
- Review workflow: issue-page proposals, proposals list, approve, reject, revert.
- Audit trail with before/after values and actors.
- Optional auto-apply, limited to description, priority and assignee.
- Stale detection so an approval cannot overwrite someone else's edit.
- REST API for listing, showing, approving, rejecting and reverting proposals,
  plus a manual analysis trigger.
- Runs page and the `redmine_sensei:prune` / `redmine_sensei:stats` rake tasks.
- Provider key can be supplied through `REDMINE_SENSEI_API_KEY`.
