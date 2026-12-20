# Redmine Sensei

**Auditable AI automation for Redmine.** A language model proposes changes to an
issue, a deterministic policy filters them, a person approves, and the change is
written through Redmine's own permission and workflow rules — with before/after
values recorded so it can be reverted.

![Version](https://img.shields.io/badge/version-1.6.1-blue)
![Redmine](https://img.shields.io/badge/Redmine-6.0%2B-b32024)
![Ruby](https://img.shields.io/badge/Ruby-3.3%2B-cc342d)
![License](https://img.shields.io/badge/license-MIT-green)
[![CI](https://github.com/Arean82/redmine_sensei/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Arean82/redmine_sensei/actions/workflows/ci.yml)

**Version 1.6.1** · Redmine 6.0+ · MIT

[Repository](https://github.com/Arean82/redmine_sensei) ·
[Issues](https://github.com/Arean82/redmine_sensei/issues) ·
[Releases](https://github.com/Arean82/redmine_sensei/releases) ·
[Changelog](CHANGELOG.md) ·
[User manual](docs/USER_MANUAL.md) ·
[Documentation](docs/)

---

## Table of contents

- [Overview](#overview)
- [Modes](#modes)
- [Safety model](#safety-model)
- [Architecture](#architecture)
- [Feature matrix](#feature-matrix)
- [Compatibility](#compatibility)
- [Installation](#installation)
- [Configuration reference](#configuration-reference)
- [Rules reference](#rules-reference)
- [Permissions](#permissions)
- [Review workflow](#review-workflow)
- [Providers](#providers)
- [REST API](#rest-api)
- [MCP endpoint](#mcp-endpoint)
- [Operations](#operations)
- [Security and data egress](#security-and-data-egress)
- [Limits and scaling](#limits-and-scaling)
- [Testing](#testing)
- [Versioning and releases](#versioning-and-releases)
- [Limitations](#limitations)
- [Support](#support)
- [Contributing](#contributing)
- [License](#license)

## Overview

Most Redmine AI plugins add a chat box. Sensei answers a different question: *if
a model is allowed to touch my issues, what could go wrong, and what can I show
afterwards?*

The answer is structural:

- the model **never writes**. It only proposes;
- every proposal is filtered against the rule and against Redmine's own data
  before it is stored;
- a **named person** approves, and Redmine's permissions decide whether the write
  is allowed;
- every decision is **recorded**, with the values before and after;
- an applied change can be **reverted** while the issue still matches what was
  written.

If you want a conversational assistant, use a chat plugin. If you want automation
you can audit, this is the shape.

## Modes

**Enable Sensei** is the on/off switch. Under it, **Mode** decides how far the
plugin reaches. The value is normalised on read, so an unknown or missing mode is
always `default` — an upgrade can never land in an undefined state — and a change
of value is written to the audit trail as `mode_changed`, with the previous mode,
the new one and the actor.

| Surface | Default | AI-first |
| --- | --- | --- |
| Rules, proposals, review and revert | yes | yes |
| REST API and MCP endpoint | yes | yes |
| Skill registry at *Administration → Sensei skills* | yes | yes |
| Tool loop inside an analysis (`max_tool_calls`, `tool_timeout`) | yes | yes |
| Ask panel, `/projects/:project_id/sensei_chat` | closed (`403`) | open |
| Retrieval search, `/projects/:project_id/sensei_search` | closed (`403`) | open |
| *Ask Sensei* in the project menu | hidden | shown |

Two things the mode deliberately does **not** change: the validation of a write,
which is `Policy` and `Applier` in every mode, and the permissions a request
needs. Closing a surface in Default is an extra gate in front of the permission
check, never a replacement for it.

A skill and its tools belong to a **rule**, and a rule runs in either mode. The
mode decides which surfaces a person can reach; the rule decides what an analysis
may do. That is why an installation can keep governed automation on `default`
forever and never expose a chat panel.

## Safety model

| Gate | Enforced by | Effect |
| --- | --- | --- |
| Field whitelist | `Policy` | A field the rule does not allow is dropped before storage |
| Value validation | `Policy` + Redmine validators | IDs must resolve to real priorities, statuses, project trackers and assignable principals; custom fields are validated with their own format |
| No-op removal | `Policy` | A proposed value equal to the current one never becomes a proposal |
| Human decision | `ProposalsController` | Approve, reject or revert require `review_sensei_proposals` |
| Redmine authorisation | `Applier` uses `Issue#safe_attributes=` | Role permission and workflow rules are applied by Redmine, not re-implemented |
| Stale detection | `Applier` | An approval cannot overwrite an edit made after the proposal |
| Reversibility | `Applier#revert!` | Before/after values are stored; revert is refused if the issue moved again |
| Dry run | `Applier` | When on, **no** code path writes to an issue, including approval |
| Loop prevention | `RedmineSensei.without_dispatch` | Writes made by Sensei cannot trigger another analysis |
| Budgets | `Budget` | Daily call and token limits, plugin-wide and per rule |
| Mode gate | `RedmineSensei.ai_first?` | In Default mode every AI-first route, menu entry and asset is closed |
| Skill whitelist | `SkillRunner` + `Policy` | A skill runs through the rule it is bound to; it cannot propose a field the rule does not allow |
| Read-only tools | `Tools.execute` | A tool that is not declared read-only raises instead of running, and every tool reads through `Issue.visible` |
| Tool budget | `max_tool_calls`, `tool_timeout` | The tool loop is bounded per run; a slow tool is killed on timeout |
| Retrieval isolation | `Retriever#candidates` | Visibility and project are filtered before similarity, so a private or foreign record cannot appear even as a score |
| Ask and propose | `ChatService` | An answer may suggest a change, which becomes a pending proposal; the chat never writes an issue |

## Architecture

```mermaid
flowchart TD
    A[Issue saved] -->|issue_created / issue_updated| B{Rule matches}
    S[ScheduledSweepJob<br/>issue_scheduled] --> B
    M[Analyze now button] --> B
    B -->|no| Z[Nothing happens]
    B -->|yes| C[Prompt assembly]
    C --> C1[Rule instruction]
    C --> C2[Past decisions<br/>rejected + accepted]
    C --> C3[Semantic neighbours<br/>optional embeddings]
    C1 --> D[Provider call<br/>schema → json_object → none]
    C2 --> D
    C3 --> D
    D --> P{Policy}
    P -->|not whitelisted| F[Dropped, reason recorded]
    P -->|invalid id or value| G[Refused, reason recorded]
    P -->|valid| R{Second pass<br/>optional}
    R -->|drop| F
    R -->|keep| H[Proposal · pending<br/>confidence stored]
    H --> I{Reviewer}
    I -->|approve| J[Applier<br/>safe_attributes as the reviewer]
    I -->|reject| K[Rejected + reason code<br/>becomes an example]
    J --> L[Audit: before / after]
    L --> N[Revert while issue unchanged]
    H --> O[Confidence floor]
    O -->|below floor| I
    O -->|at or above| J
    K -.->|feeds next prompt| C2
    L -.->|feeds next prompt| C2
```

Every step is recorded in `sensei_runs` (the model call, with per-field
outcomes) and `sensei_audit_entries` (what was proposed, applied, rejected,
reverted or refused). An `issue_scheduled` rule enters the same pipeline from
`ScheduledSweepJob`, which selects stale issues inside the rule's scope instead
of waiting for a save. Rejections and applied changes come back as examples on
the next analysis, so the instruction improves without being edited. Full
component, data-model and failure-mode reference:
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Feature matrix

**Automation**

| Capability | Detail |
| --- | --- |
| Event triggers | `issue_created`, `issue_updated` (only when a governed field changed) |
| Scheduled trigger | `issue_scheduled` with per-rule `stale_days` and `cooldown_days`, swept by cron or a button |
| Manual trigger | *Analyze now* on the issue page, or `POST /projects/:id/sensei/analyze/:issue_id` |
| Multi-agent analysis | Off by default. A leader splits the fields a rule allows across worker calls and merges the answers; the policy filter and approval path are unchanged |
| Vector store | `internal` (plugin table, compared in Ruby) or `qdrant` (mirrored points, search answered by Qdrant, falls back to internal on failure) |
| Optional auto-apply | Limited to description, priority and assignee; anything touching subject, tracker or status always waits for a person |
| Deduplication | An identical pending proposal from the same rule is skipped and recorded |
| Confidence | Per-field 0–100% from the model; the pending queue is ordered by the lowest one |
| Second pass | Optional extra call that drops changes the model will not defend |
| Learning | Rejected and accepted proposals of the rule are replayed into the next prompt |
| Classification | Tracker, category and priority rules can be routed to a cheaper model |
| Semantic context | Optional embeddings find similar issues and possible duplicates (no database extension) |
| Structured output | A JSON Schema per rule; providers that reject it fall back to `json_object`, then to none |

**Assistant (AI-first)**

| Capability | Detail |
| --- | --- |
| Ask panel | Project-scoped conversation with cited answers; one conversation per user per project (`use_sensei_chat`) |
| Streaming | The answer is written into the panel as the model produces it (server-sent events); without JavaScript the answer arrives on the next page |
| Grounded answers | Context comes from the retrieval index, filtered by `Issue.visible` before any similarity is computed |
| Ask, never write | A suggested change becomes a normal pending proposal and is validated by the same `Policy` as an analysis |
| Retrieval search | `/projects/:id/sensei_search` over issues, comments and wiki pages, HTML and JSON |
| Indexing | `redmine_sensei:index` builds vectors explicitly; nothing spends provider budget in the background |
| Skills | Code-registered or database-defined capabilities, each bound to a rule through `skill_key` |
| Tools | Six read-only built-in tools, bounded by `max_tool_calls` and `tool_timeout`, every read through `Issue.visible` |
| Per-project skills | `sensei_skill_projects` decides which skills a project may use; no row means not enabled |
| Inline completion | Tab-to-accept continuation on the issue description **and the wiki editor**, gated on `use_sensei_chat`, metered per user |
| Health report | *Project health* in the project menu: open, overdue, stale, hours and comments, with a model-written summary and a deterministic fallback |
| Test invoke | Run a skill against one issue from the admin screen without creating a proposal |
| Per-user quota | `user_daily_call_limit` counts questions per person per day in `sensei_usages` |

**Governance**

| Capability | Detail |
| --- | --- |
| Deterministic policy | Whitelist, ID/value validation, no-op removal, subject length from Redmine's own validator |
| Custom fields | Addressed as `cf_<id>`, validated by field format, current and possible values sent to the model |
| Audit trail | Actor, action and before/after values, append-only |
| Revert | Restores the recorded values if the issue has not moved again |
| Rejection reasons | Fixed set (`wrong_value`, `bad_wording`, `hallucinated`, `not_needed`, `other`), aggregated for 30 days |
| Dry run | Blocks every write while still producing proposals |

**Operations**

| Capability | Detail |
| --- | --- |
| Runs page | Status, model, tokens, latency, error and per-field policy outcome per call |
| Budgets | Daily call and token limits, plugin-wide or per rule, counted from `sensei_runs` |
| Retention | `redmine_sensei:prune`, plus a **Prune now** button with the last-prune time |
| Model detection | Reads the provider's `/models` endpoint; typing a name always works |
| Translations | Every string is a locale key; `redmine_sensei:locales` reports what a translation misses |
| CI | GitHub Actions workflow, matrix over two Redmine branches and three Ruby versions, plus the evaluation harness |
| Evaluation harness | `redmine_sensei:evaluate` replays recorded model answers through the real pipeline |

**Integration**

| Capability | Detail |
| --- | --- |
| REST API | Proposals: list, show, approve, reject, revert, bulk; analysis trigger; model list; retrieval search; Ask panel (AI-first only) |
| MCP endpoint | JSON-RPC 2.0 with `list_proposals`, `get_proposal`, `approve_proposal`, `reject_proposal` and attachment `resources/list` / `resources/read` (off by default), plus `ai_chat` (plain completion) when `mcp_chat_enabled` is on. Auth: Redmine API key, a generated `mcp_server_token` bearer (auto-generated on the MCP tab), or an OAuth2 bearer token from `POST /sensei_mcp/token` after dynamic client registration at `POST /sensei_mcp/register`. `initialize` returns the live `instructions` from the settings; the saved server-mode settings can be downloaded as XML (`sensei_mcp_settings.xml`) for another plugin |
| MCP client | Administration → **MCP servers**: any number of external servers, each streamable HTTP or stdio, with its own prefix, token, cache lifetime, timeout and instructions. A JSON list on the MCP tab adds more for installations without the admin page — the two are combined, never one replacing the other. Discovered tools are registered read-only as `<prefix><tool>` (off until a server is added). The page also imports a server from an exported XML file (`<agile-mcp version="1">` or any `<…-mcp>` file with endpoint and token): pick the file, preview (token masked), then create the server. An **Add MCP clients** repeater adds any number of clients in one save; prefixes must be unique |
| Context providers | Other plugins can append prompt context via `RedmineSensei.register_context_provider` |
| Provider key | Database setting or `REDMINE_SENSEI_API_KEY`, the environment taking precedence |

## Compatibility

| Component | Supported |
| --- | --- |
| Redmine | 6.0 or later (declared). Verified on **7.0.3**; CI also targets **6.1-stable** |
| Rails | As shipped with the Redmine release (verified on 8.1.4) |
| Ruby | As required by your Redmine: 6.1 allows `< 3.5`, 7.0 allows `< 4.1`. Verified locally on **3.3.8, 3.4.8 and 4.0.1** (Redmine 7.0); CI: 3.3, 3.4, 4.0 on 7.0, 3.3 and 3.4 on 6.1 |
| Database | Any Redmine-supported database. Only ANSI SQL is used (`COALESCE`, bind parameters) |
| Queue | ActiveJob with a running worker (Redmine's default production setup) |
| Provider | Six built-in wire formats — OpenAI-compatible, Anthropic, Gemini, Cohere, Vertex AI, Bedrock — plus any other through a registered protocol adapter ([docs/PROTOCOLS.md](docs/PROTOCOLS.md)) |
| Gems | **None added** to the host bundle |

Migrations are `ActiveRecord::Migration[6.1]` with `change`, so they roll back
cleanly. They are owned by Redmine's task and recorded under the
`<version>-redmine_sensei` key; running `db:migrate` instead would not register
them.

## Installation

Requires Redmine 6.0 or newer. From the Redmine root:

```sh
cd /path/to/redmine   # your Redmine home directory (or cd $REDMINE_HOME)

git clone https://github.com/Arean82/redmine_sensei.git plugins/redmine_sensei

# One migration run per environment you actually use.
RAILS_ENV=production  bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei
RAILS_ENV=development bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei
```

Restart the application **and the job worker** afterwards. The plugin is disabled
until an administrator configures it.

Without git, download the archive from
[Releases](https://github.com/Arean82/redmine_sensei/releases), unpack it as
`plugins/redmine_sensei`, then run the two migrate commands above.

### Verify

```sh
RAILS_ENV=production bin/rails runner \
  'puts RedmineSensei::VERSION; puts (SenseiRule.column_names & %w[daily_call_limit daily_token_limit stale_days cooldown_days]).inspect'
```

Expected (for this release):

```
1.6.1
["daily_call_limit", "daily_token_limit", "stale_days", "cooldown_days"]
```

### Development environment

Redmine's `config/environments/development.rb` requires the `listen` gem, which
sits in the `development` group. If your bundle was installed excluding that
group — Redmine ships `.bundle/config` with `BUNDLE_WITHOUT: "development:test"`
— `RAILS_ENV=development` aborts with:

```
Gem::LoadError: listen is not part of the bundle. Add it to your Gemfile.
```

Fix it once, then re-run the development migrate:

```sh
bin/bundle config set --local without test
bin/bundle install
RAILS_ENV=development bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei
```

To go back to the shipped setting: `bin/bundle config set --local without development:test`.
Production is unaffected either way — it does not load `listen`.

## Configuration reference

**Administration → Plugins → Redmine Sensei → Configure**

The page is split into six tabs — **General**, **Provider**, **Behaviour**,
**Retrieval**, **MCP**, **Budget and retention** — so the provider block stops
sitting between the switch and the budgets. Every tab is in the page and is
submitted on save, so switching tabs never loses a value.

While **Enable Sensei** is off, only the **General** tab is offered; the other
five appear once it is enabled and saved. Their panels are hidden rather than
removed, because a field that is not posted is reset on save. With it on but the
endpoint or model unset, a warning above the tabs links straight to **Provider** —
a notice, not a lock.

| Setting | Default | Purpose |
| --- | --- | --- |
| Enable Sensei | off | Master switch; nothing is analysed while off |
| Mode | default | `default` = automation only; `ai_first` also opens the Ask panel and the retrieval search |
| API endpoint | — | Base URL (`https://api.example.com/v1`) or the full `/chat/completions` URL |
| API key | — | Sent as `Authorization: Bearer`, `x-api-key` or `x-goog-api-key` depending on the protocol; stored encrypted when saved here; `REDMINE_SENSEI_API_KEY` wins when set |
| Protocol | auto | Wire format: auto-detect from the endpoint, or pin `openai`, `anthropic` or `gemini` |
| Model | — | Provider's model id. **Detect models** fills suggestions; typing always works |
| Max output tokens | 1024 | Required by native Claude, optional elsewhere |
| Temperature | 0.2 | Clamped to 0.0–2.0; invalid values fall back |
| Request timeout | 60 s | Per provider call; invalid values fall back |
| Max pending proposals per issue | 3 | Analysis is skipped above this per issue |
| Daily call limit | 0 (off) | Provider calls per day across the plugin |
| Daily token limit | 0 (off) | Prompt + completion tokens per day across the plugin |
| Recent comments in the prompt | 5 | Only comments the rule's author may read |
| Additional system instructions | — | Appended to every prompt, for house style |
| Dry run | off | No write reaches an issue; proposals are still created |
| Retention | 90 days | Used by `redmine_sensei:prune` and **Prune now** |
| Scheduled batch limit | 50 | Analyses per scheduled sweep |
| MCP endpoint | off | Enables `POST /sensei_mcp` |
| MCP AI chat | off | Adds the `ai_chat` tool to `POST /sensei_mcp`; requires `use_sensei_chat` and counts against the per-user daily question limit |
| MCP access token | — | Bearer token for other plugins to call `POST /sensei_mcp`; auto-generated on the MCP tab and included in the XML download |
| Second-pass review | off | Extra call that drops changes the model no longer defends |
| Fast model | — | Used only for classification rules (tracker, category, priority) |
| Fallback model | — | Tried once on throttle, refusal or transport failure |
| Auto-apply confidence floor | 0 (off) | Percent; auto-apply is refused below it |
| Learn from past decisions | on | Puts this rule's rejected and accepted proposals in the prompt |
| Semantic context | off | Embedding lookup for similar issues and duplicates |
| Embedding model | — | Required by semantic context, e.g. `text-embedding-3-small` |
| Similarity threshold | 0.80 | Cosine similarity below which a neighbour is ignored |
| Similar issues shown | 5 | Neighbours pasted into the prompt and stored on the proposal |
| Examples per kind | 5 | How many rejected and how many accepted proposals are pasted in |
| Max tool calls | 4 | Upper bound on tool round trips inside one analysis |
| Tool timeout | 5 s | A tool that runs longer is killed and the run records the timeout |
| Per-user daily questions | 0 (off) | Ask-panel questions per person per day, counted in `sensei_usages` |
| Archive the prompt on every run | off | Stores the exact message list on `sensei_runs.prompt_text`, capped at 64 000 characters, shown collapsed on the runs screen and deleted with the run by prune. Off: it is the largest and most sensitive column the plugin writes |
| Bedrock Converse tool calling | on | Sends Llama and Mistral tool requests to `/converse` with a standard `toolConfig`. Off falls back to the JSON envelope for a model id that rejects it |
| Bedrock JSON-envelope tool calling | on | The fallback, used by Titan (no tool use in AWS) and by Llama/Mistral with Converse off |

Prefer the environment variable for the key: Redmine stores settings in the
database, where they end up in dumps and backups.

```sh
REDMINE_SENSEI_API_KEY=sk-...   # set it for the web process and the worker
```

## Rules reference

**Administration → Sensei rules.** A rule consists of:

| Part | Meaning |
| --- | --- |
| Project | One project, or empty for every project with the module enabled |
| Trigger | `issue_created`, `issue_updated`, or `issue_scheduled` |
| Fields | Any of `subject`, `description`, `priority_id`, `assigned_to_id`, `tracker_id`, `status_id`, plus issue custom fields as `cf_<id>` (at least one) |
| Instruction | The administrator's task for the model |
| Auto-apply | Honoured only when every change is limited to description, priority or assignee |
| Budget | Optional per-rule daily call and token limits (0 defers to the plugin setting) |
| Scheduling | `stale_days` and `cooldown_days`, used by the scheduled trigger |
| Kind | `field_edit`, `note`, `report` or `classification`, set on the form; describes the output the rule produces |
| Skill | Optional binding to a registered skill, chosen on the form: the skill supplies the instruction and its tools, the rule keeps its own field whitelist |
| Tools | Read-only tools the analysis may call, from the registry described in [docs/SKILLS.md](docs/SKILLS.md) |
| Target | `The issue` (default) or `Its project`: a project rule proposes project name, description and project custom fields (`pcf_<id>`), and always waits for a reviewer |
| Enabled | Disabled rules are never matched |

The rules page shows pending counts, last run status, and rejection reasons for
the last 30 days.

**Assignees.** A rule can assign users and, when *Administration → Settings →
Issues → Allow group assignment* is enabled, groups as well: the policy validates
against `Project#assignable_users`, which returns both. A principal that is not
assignable in the project is refused with a reason rather than dropped silently.

## Permissions

Enable the **Sensei** module per project (*Project → Settings → Modules*) and
grant permissions to roles (*Administration → Roles and permissions*):

| Permission | Scope | Grants |
| --- | --- | --- |
| `view_sensei_proposals` | Project | See proposals on the issue page, in the list and over the API |
| `review_sensei_proposals` | Project | Approve, reject, revert, bulk actions, MCP approve/reject |
| `run_sensei_analysis` | Project | *Analyze now* and the API analysis trigger |
| `use_sensei_chat` | Project | The Ask panel, its stream and inline completion — separate from review, so a project can allow automation without letting anyone talk to the assistant. Skill test invocation stays administrator-only |
| `view_sensei_reports` | Project | The project health report |
| `manage_sensei_budget` | Project | The project's daily call and token ceiling (Project menu → **Sensei budget**) |
| Rule management | Global | Administrators only: a rule decides which fields any project's issues may change |

The cross-project proposal list is administrator-only, because Redmine's
permission model has no global equivalent for a project permission.

## Review workflow

Open an issue: pending proposals appear below the details block with the
rationale, the proposed values and Approve/Reject buttons. The proposal page adds
the **before** value recorded when the proposal was made, the audit log, and — for
an applied proposal — the revert action.

The proposals list adds a checkbox per pending proposal and one action for the
selection. Each proposal is authorised and applied on its own, so a stale item is
reported and skipped instead of aborting the batch.

A rejection carries a reason from a fixed set — *Wrong value*, *Bad wording*,
*Invented content*, *Not needed*, *Other* — plus an optional note. The rules page
aggregates them, which is the quickest signal that a rule's instruction needs
rewriting.

## Providers

Sensei speaks **six wire formats**, chosen by the **Protocol** setting:

| Protocol | What it speaks |
| --- | --- |
| `auto` (default) | Picks from the endpoint host; see below |
| OpenAI-compatible | `POST {endpoint}/chat/completions`, `Authorization: Bearer` |
| Anthropic (native) | `POST {endpoint}/messages`, `x-api-key` + `anthropic-version` |
| Google Gemini (native) | `POST {endpoint}/models/{model}:generateContent`, `x-goog-api-key` |
| Cohere (native) | `POST {endpoint}/v2/chat`, `Authorization: Bearer` |
| Google Vertex AI | Gemini's body at `…/publishers/google/models/{model}:generateContent`, OAuth bearer token; embeddings via `:predict` |
| AWS Bedrock | SigV4-signed; families: Claude, Titan, Llama, Mistral, Cohere. Claude and Cohere declare tools in their own `invoke` body, Llama and Mistral use the native **Converse** `toolConfig`, Titan keeps the JSON envelope because AWS offers no tool use for it. All five stream (streaming always uses `invoke-with-response-stream`). AWS credentials have their own settings block; `REDMINE_SENSEI_AWS_*` wins |

A fourth wire format is a registration, not a core change: another plugin calls
`RedmineSensei.register_protocol` and the name appears in the Protocol setting on
its own. See [docs/PROTOCOLS.md](docs/PROTOCOLS.md).

**Auto-detection** looks only at the endpoint host: `api.anthropic.com` means
native Claude, `generativelanguage.googleapis.com` means native Gemini,
`*-aiplatform.googleapis.com` means Vertex, `api.cohere.com` means Cohere,
`bedrock-runtime.*.amazonaws.com` means Bedrock, anything else is treated as
OpenAI-compatible. Pin the protocol when a proxy or gateway
hides the host.

| Provider | Endpoint | Protocol | Model list |
| --- | --- | --- | --- |
| OpenAI | `https://api.openai.com/v1` | OpenAI-compatible | Yes |
| Anthropic (native) | `https://api.anthropic.com/v1` | Anthropic | Yes |
| Google Gemini (native) | `https://generativelanguage.googleapis.com/v1beta` | Gemini | Yes |
| OpenRouter | `https://openrouter.ai/api/v1` | OpenAI-compatible | Yes |
| Groq | `https://api.groq.com/openai/v1` | OpenAI-compatible | Yes |
| Together | `https://api.together.xyz/v1` | OpenAI-compatible | Yes |
| Fireworks | `https://api.fireworks.ai/inference/v1` | OpenAI-compatible | Yes |
| DeepSeek | `https://api.deepseek.com/v1` | OpenAI-compatible | Yes |
| Mistral | `https://api.mistral.ai/v1` | OpenAI-compatible | Yes |
| xAI (Grok) | `https://api.x.ai/v1` | OpenAI-compatible | Yes |
| Ollama | `http://localhost:11434/v1` | OpenAI-compatible | Yes |
| vLLM / LM Studio / llama.cpp | `http://host:8000/v1` | OpenAI-compatible | Yes |
| Gemini via its OpenAI layer | `https://generativelanguage.googleapis.com/v1beta/openai` | OpenAI-compatible | Often |
| Azure OpenAI | `https://<res>.openai.azure.com/openai/deployments/<dep>?api-version=…` | OpenAI-compatible | No — type the deployment |
| AWS Bedrock | — | front it with LiteLLM | — |

### What differs per protocol

Everything below is handled by the adapter, so a rule, a skill and a proposal
behave the same whichever provider answers.

| | OpenAI-compatible | Anthropic | Gemini |
| --- | --- | --- | --- |
| Auth header | `Authorization: Bearer` | `x-api-key` | `x-goog-api-key` |
| System prompt | a `system` message | top-level `system` field | `systemInstruction` |
| `max_tokens` | optional | **required** (defaults to 1024) | `maxOutputTokens` |
| Tool calls | `tool_calls` on the message | `tool_use` blocks | `functionCall` parts |
| Tool results | `role: tool` | `tool_result` block | `functionResponse` part |
| Structured output | `response_format` (`json_schema` → `json_object` → none) | prompt-only, `JsonReader` extracts the JSON | `responseMimeType: application/json` |
| Embeddings | `/embeddings` | **none — the API has no embeddings endpoint** | `:embedContent` |

Two consequences worth knowing:

- **Native Claude cannot embed.** Retrieval search and semantic context are
  unavailable on that protocol rather than failing per request; the settings page
  says so, and `Embedder#available?` returns false. Use Gemini, OpenAI or
  `embedding_model` against a different provider if you need them alongside
  Claude.
- **Azure rejects the `api-key` header.** Keep it on the OpenAI-compatible
  protocol with an Entra ID bearer token; the query string is preserved.

### Model detection

1. Save the endpoint, key and model settings.
2. Press **Detect models** beside the field. Sensei calls `GET {endpoint}/models`
   server-side (the key never reaches the browser), caches the result for an hour
   and offers it as autocomplete.
3. If the provider has no `/models` endpoint, the page shows the provider's own
   error and the field still accepts a typed name.

```sh
RAILS_ENV=production bin/bundle exec rake redmine_sensei:models
```

The list is a convenience, never a constraint: nothing validates the model name
against it.

## REST API

Redmine's REST API must be enabled (*Administration → Settings → API*).
Authenticate with `X-Redmine-API-Key` (or the `key` parameter); permissions and
visibility are identical to the web interface.

```
GET  /sensei_proposals.json
GET  /sensei_proposals/:id.json
POST /sensei_proposals/:id/approve.json
POST /sensei_proposals/:id/reject.json
POST /sensei_proposals/:id/revert.json
POST /sensei_proposals/bulk.json
POST /projects/:project_id/sensei/analyze/:issue_id.json
GET  /sensei_models.json
GET  /projects/:project_id/sensei_search.json?q=...      # AI-first only
GET  /projects/:project_id/sensei_chat.json              # AI-first only
POST /projects/:project_id/sensei_chat.json
POST /projects/:project_id/sensei_chat/stream            # SSE, AI-first only
GET  /projects/:project_id/sensei_report.json?days=7     # AI-first only
POST /sensei_completions                                 # AI-first only
```

The two AI-first endpoints answer `403` while the plugin is in `default` mode,
whatever the API user's permissions are.

`409` means the issue changed since the proposal was made; `422` means the write
was refused; `403` also covers dry run. Full reference with examples:
[docs/API.md](docs/API.md).

## MCP endpoint

Off by default. Enable it under *MCP endpoint* in the plugin settings; it then
answers JSON-RPC 2.0 at `POST /sensei_mcp` using Redmine API-key
authentication. Every tool runs as the calling user and is bound by the same
project permissions as the web interface.

| Tool | Arguments | Needs |
| --- | --- | --- |
| `list_proposals` | `status` (optional) | view permission on each proposal's project |
| `get_proposal` | `id` | the same |
| `approve_proposal` | `id`, `note` (optional) | `review_sensei_proposals` |
| `reject_proposal` | `id`, `reason`, `note` (optional) | `review_sensei_proposals` |

Methods: `initialize`, `ping`, `tools/list`, `tools/call`. Anonymous callers are
refused with JSON, never a login redirect.

## Operations

| Topic | Detail |
| --- | --- |
| Queue | Analysis runs in `RedmineSensei::AnalyzeIssueJob` on the default queue; a worker must be running |
| Scheduled sweep | `redmine_sensei:triage` queues `ScheduledSweepJob`; cron it. `LIMIT` caps analyses per run |
| Budgets | Counted from `sensei_runs` for the current day, at three levels — plugin, project, rule — checked narrowest-first; exceeding a limit records a skipped run and spends nothing |
| Retention | `redmine_sensei:prune` or **Prune now**; applied proposals are never deleted |
| Diagnostics | `redmine_sensei:stats`; the runs page shows per-field outcomes, and the archived prompt when `store_prompts` is on |
| Translations | `redmine_sensei:locales LOCALE=<code> VERBOSE=1` |
| Logging | Lines are prefixed `redmine_sensei:`; keys are never logged |

Cron examples:

```cron
30 6 * * * cd /path/to/redmine && RAILS_ENV=production bin/bundle exec rake redmine_sensei:triage   # your Redmine home directory (or $REDMINE_HOME)
15 3 * * * cd /path/to/redmine && RAILS_ENV=production bin/bundle exec rake redmine_sensei:prune   # your Redmine home directory (or $REDMINE_HOME)
```

Install, upgrade, uninstall, backup, monitoring and a troubleshooting table:
[docs/OPERATIONS.md](docs/OPERATIONS.md).

## Security and data egress

Full reference: [docs/SECURITY.md](docs/SECURITY.md). Summary:

- Issue content is untrusted input; model output is untrusted output. The model's
  answer is parsed as a proposal and never executed.
- The key can live in `REDMINE_SENSEI_API_KEY` instead of the database.
- An analysis sends: the issue's subject, description, tracker, status, priority
  and assignee; the rule instruction and any system instructions; up to 100
  reference labels; up to 5 recent comments; attachment **names** (not contents);
  and up to 5 other open issue subjects in the same project.
- Comments and neighbouring issues are filtered with `Journal.visible` /
  `Issue.visible` for the **rule's author**, so private issues and private notes
  are never sent.
- `dry_run`, budgets, `max_pending_proposals` and the batch cap bound cost and
  blast radius.

## Limits and scaling

These are design limits, not benchmarks:

| Limit | Value | Where set |
| --- | --- | --- |
| Analyses per scheduled sweep | 50 | `scheduled_batch_limit`, or `LIMIT` |
| Pending proposals per issue | 3 | `max_pending_proposals` |
| Reference labels per prompt field | 100 | constant |
| Neighbouring issues per prompt | 5 | constant |
| Comments per prompt | 5 | `max_prompt_journals` |
| Past decisions per prompt | 5 rejected + 5 accepted | `feedback_example_limit` |
| Embedding candidates per analysis | 500 issues | `Embedder::CACHE_ROWS` |
| Neighbours per prompt | 5 | `similarity_examples` |
| Provider timeout | 60 s | `request_timeout` |
| Retries per call | 1 | 429/5xx only |

One job per issue event, not per rule, so ten rules still enqueue one job.
Proposal listing is paginated and the plugin adds only indexes it needs
(`sensei_proposals(issue_id, status)`, `sensei_runs(created_at)`).

## Testing

58 test files, verified on Redmine 7.0.3 / Rails 8.1.4 on three
interpreters — Ruby 3.3.8, 3.4.8 and 4.0.1:

```
648 runs, 1793 assertions, 0 failures, 0 errors, 0 skips
```

```sh
REDMINE_PLUGINS_DIRECTORY=/path/to/plugins bin/rails test /path/to/plugins/redmine_sensei/test
```

Coverage includes the policy (core and custom fields), applier (apply, revert,
stale, permission refusal, dry run), analyzer (prompt, dedup, budgets), JSON
reader, settings, provider client (retries, error mapping, `response_format`
fallback), pruner, dispatcher, scheduler sweep, MCP tools, locale integrity, the
tool registry and loop, the skill registry and per-project gate, retrieval,
the Ask panel including its answer stream and the text extractor behind it, the
eight AI-first safety invariants, and every HTML and JSON controller.

### Running the suite in isolation

`REDMINE_PLUGINS_DIRECTORY` changes which plugins Redmine registers, but Rails
still autoloads `plugins/*/app/overrides/**` from the real `plugins/` directory,
and `redmine_base_deface` globs that path itself. An isolated run can therefore
carry another plugin's Deface override while its views are missing, which turns
the decorated page into a 404 — `additionals`'s `wiki/edit` override is the known
case. Run against the full plugin directory when you need the whole set; see
[docs/OPERATIONS.md](docs/OPERATIONS.md).

### Running the suite on a machine that is not CI

Two environment facts break a naive run on a normal installation. Neither is a
plugin defect, and CI does not hit either because it checks out a clean Redmine.

**1. The bundle must include the `test` group.** Redmine's `test/test_helper.rb`
requires `mocha`, which lives in the test group. If `.bundle/config` carries
`BUNDLE_WITHOUT: development:test`, the suite aborts with
`cannot load such file -- mocha/minitest`. Point Bundler at a config that keeps
the group:

```sh
mkdir -p /tmp/sensei_app_config
printf -- '---\nBUNDLE_PATH: "~/.sensei-bundle"\nBUNDLE_WITH: "test"\nBUNDLE_WITHOUT: "development"\n' > /tmp/sensei_app_config/config
BUNDLE_APP_CONFIG=/tmp/sensei_app_config bin/bundle check
BUNDLE_APP_CONFIG=/tmp/sensei_app_config REDMINE_PLUGINS_DIRECTORY=/path/to/plugins \
  bin/rails test /path/to/plugins/redmine_sensei/test
```

The same setting is what makes `RAILS_ENV=development` boot: `development.rb`
requires `listen`, which your default `.bundle/config` may be excluding.

**2. A schema with `pgroonga` cannot be loaded by a non-superuser role.** Redmine
7 enables the `pgroonga` extension and declares four `using: :pgroonga` indexes in
`db/schema.rb`. Unless the database role may create the extension, `bin/rails test`
fails in `db:test:load_schema` with `PG::InsufficientPrivilege`, then
`PG::UndefinedObject: access method "pgroonga" does not exist`. Either grant the
role superuser rights, or build the test database from a copy of the schema
without those five lines:

```sh
cd /path/to/redmine   # your Redmine home directory (or cd $REDMINE_HOME)
python3 - <<'PY'
src, out = 'db/schema.rb', '/tmp/sensei_schema.rb'
lines = open(src, encoding='utf-8').read().split('\n')
kept = [l for l in lines
        if 'enable_extension "pgroonga"' not in l
        and not ('pgroonga' in l and l.strip().startswith('t.index'))]
open(out, 'w', encoding='utf-8').write('\n'.join(kept))
PY
RAILS_ENV=test SCHEMA=/tmp/sensei_schema.rb bin/rails db:schema:load
```

Then sync `ar_internal_metadata.schema_sha1` to the SHA-1 of the real
`db/schema.rb`, so Rails does not reload the schema (and truncate
`schema_migrations`) on the next run. `db/schema.rb` itself is never edited:

```sh
SHA=$(python3 -c "import hashlib;print(hashlib.sha1(open('db/schema.rb','rb').read()).hexdigest())")
SENSEI_SCHEMA_SHA="$SHA" RAILS_ENV=test bin/rails runner 'ActiveRecord::Base.connection.execute("UPDATE ar_internal_metadata SET value = \x27#{ENV["SENSEI_SCHEMA_SHA"]}\x27 WHERE key = \x27schema_sha1\x27")'
```

CI runs the same suite in `.github/workflows/ci.yml`:

| Redmine | Ruby |
| --- | --- |
| 6.1-stable | 3.3, 3.4 |
| 7.0-stable | 3.3, 3.4, 4.0 |

Ruby 3.2 is end-of-life (2026-04-01) and is deliberately not tested.

## Screenshots

All four were captured from a live instance using the demo data described below;
the project shown is the disposable `sensei-demo` sample.

| Proposal review | Runs and usage |
| --- | --- |
| ![Proposal review](docs/images/proposal-review.png) | ![Runs](docs/images/runs.png) |

| Ask panel (AI-first mode) | Project health |
| --- | --- |
| ![Ask panel](docs/images/ask-panel.png) | ![Project health](docs/images/project-health.png) |

## Demo data for screenshots

`script/sensei_demo_data.rb` creates a marked sample project — `sensei-demo`, three
issues, one rule, one pending proposal, three runs and two external MCP servers — so
screenshots and manual walkthroughs show real rows instead of empty tables.
Everything it creates carries the same `sensei-demo` token, and the removal deletes
exactly what the seeding created, including the demo role it adds for the screenshot
account. The two MCP servers are disabled, so a demo instance never tries to reach a
host that does not exist.

```sh
# add
bin/rails runner plugins/redmine_sensei/script/sensei_demo_data.rb add

# remove
bin/rails runner plugins/redmine_sensei/script/sensei_demo_data.rb remove
```

Both commands are idempotent: `add` calls the removal first, so running it twice
leaves one copy. It never touches usage counters, audit rows of real proposals, the
plugin settings, or any other project. Use `RAILS_ENV=production` when the instance you are
photographing runs in production mode.

## Versioning and releases

Semantic versioning: **major** for a migration or a break in the REST API or
stored data, **minor** for backwards-compatible features, **patch** for fixes.
`RedmineSensei::VERSION` in `lib/redmine_sensei.rb` is the single source of truth
— `init.rb` passes it to `Redmine::Plugin.register`, so the version shown in
*Administration → Plugins* is always that one. Every release bumps the constant,
adds a `CHANGELOG.md` section and updates the version line here, in one commit,
and is tagged `vX.Y.Z` with the changelog heading as the message.

## Limitations

- Issues only for proposals. Wikis, projects and time entries are not analysed —
  except a project-target rule, which proposes project name, description and project
  custom fields with mandatory review.
- Issue custom fields only: project, user and time-entry custom fields are not
  addressable.
- One provider configuration for the whole instance.
- Budgets are per plugin, per project or per rule; there is no per-user *spend*
  ceiling, only the per-user question count for the Ask panel.
- No in-process scheduler: the scheduled sweep needs cron or the button.
- English is the only shipped locale (the UI is fully translatable).
- No GraphQL layer, and no dependency on one. Redmine core has no GraphQL API, and
  Sensei installs and runs with no plugin beside it. Its machine surface is REST
  (`accept_api_auth` on every controller) and MCP (`POST /sensei_mcp`); GraphQL is
  out of scope rather than delegated.
- Retrieval indexes attachment **text** only, up to 20 kB, for formats readable
  without a gem; a PDF, DOCX or image is skipped rather than parsed.
- Titan tool calling on Bedrock is prompt-envelope emulation, because AWS offers no
  tool use for Titan Text. Llama and Mistral use the native Converse contract.
- Native Anthropic has no embeddings endpoint, so retrieval and semantic context are
  unavailable on that protocol.
- Prompts are stored only when **Archive the prompt on every run** is on; otherwise
  only field decisions and token counts are kept.
- Uninstalling drops the audit trail with the tables (export first).

## Support

- Bugs and feature requests: [issues](https://github.com/Arean82/redmine_sensei/issues).
- Before reporting, check the runs page and `redmine_sensei:stats`; most "nothing
  happened" cases are a disabled rule, a missing module, an idle worker or a spent
  budget, and each of those is visible there.
- Security problems: **not** the public tracker. Follow [SECURITY.md](SECURITY.md).

## Contributing

- Keep the model on the proposal side of the boundary. Nothing that parses a model
  reply may write to a Redmine model.
- Add a test to `test/unit` for behaviour and to `test/functional` for a
  controller, view or endpoint change; run the suite before opening a change.
- Update the document that describes what you changed: this file,
  [docs/USER_MANUAL.md](docs/USER_MANUAL.md),
  [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/API.md](docs/API.md),
  [docs/SKILLS.md](docs/SKILLS.md), [docs/OPERATIONS.md](docs/OPERATIONS.md) or
  [docs/SECURITY.md](docs/SECURITY.md).
- Log user-visible changes under `## [Unreleased]` in `CHANGELOG.md` using
  `Added` / `Changed` / `Deprecated` / `Removed` / `Fixed` / `Security`.
- No regular expressions in the codebase: parsing uses string operations.

The full process, including the rules a pull request is held to, is in
[CONTRIBUTING.md](CONTRIBUTING.md).

## License

MIT — see [LICENSE](LICENSE). Copyright © 2026 Arean Narrayan.
