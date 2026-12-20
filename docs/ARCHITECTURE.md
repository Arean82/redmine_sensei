# Architecture

Sensei is a small pipeline with one writer. Everything else reads, proposes or
records. This document describes the pieces, the data they touch, and what
happens when a step fails.

## Components

| Class | Responsibility |
| --- | --- |
| `RedmineSensei::Dispatcher` | Decides whether a saved issue is worth a model call. |
| `RedmineSensei::AnalyzeIssueJob` | Runs every matching rule for one issue event. |
| `RedmineSensei::ScheduledSweepJob` | Queues analysis for stale issues under `issue_scheduled` rules. |
| `RedmineSensei::Analyzer` | Builds the prompt, calls the provider, validates the answer, stores a proposal. |
| `RedmineSensei::ResponseSchema` | JSON Schema for one rule's answer: known keys, integer ids, enums for what exists. |
| `RedmineSensei::Embedder` | Optional embeddings: caches vectors per issue, finds neighbours by cosine similarity. |
| `RedmineSensei::Evaluation` | Replays recorded model answers through the pipeline; used by `rake redmine_sensei:evaluate` and CI. |
| `RedmineSensei::ToolLoop` | Bounded conversation that may call read-only tools; records one `Invocation` per call. |
| `RedmineSensei::Tools` | The tool name registry and the only place a tool is executed: read-only and timeout enforced here. |
| `RedmineSensei::BuiltinTools` | The six shipped tools, every one of them through `Issue.visible`. |
| `RedmineSensei::ToolContext` | What a tool may know: issue, identity, rule, run. Not the controller. |
| `RedmineSensei::SkillRegistry` | Merges code-registered and database skills into one list; a database skill cannot shadow a code one. |
| `RedmineSensei::Skill` | Frozen value object for one capability: instruction, tools, examples, kind. |
| `RedmineSensei::SkillRunner` | Runs one skill against one issue; `persist: false` is the admin test invoke. |
| `RedmineSensei::Retriever` | Indexes and searches issues, comments and wiki pages; visibility is applied before similarity. |
| `RedmineSensei::ChatService` | Grounded answer with citations and a proposal through `Policy`; never writes. |
| `RedmineSensei::Hooks` | The layout head hook, which asks `global_surface?` before emitting an asset. |
| `RedmineSensei::SettingsPatch` | Prepended to `SettingsController`; records a `mode_changed` audit entry. |
| `RedmineSensei::Policy` | Deterministic filter between the model and the database. |
| `RedmineSensei::LlmClient` | HTTP transport, retries, error mapping. The wire format comes from `Protocols`, so native Claude and Gemini work as well as any OpenAI-compatible endpoint. |
| `RedmineSensei::Protocols` | One adapter per wire format: URL, headers, request body, reply parsing, streaming deltas, model list, embeddings. |
| `RedmineSensei::JsonReader` | Extracts the JSON object from a model reply. |
| `RedmineSensei::Applier` | The only code that writes to an issue. |
| `RedmineSensei::Pruner` | Deletes expired diagnostics. |
| `RedmineSensei::Budget` | Daily call and token allowances, counted from runs. |
| `RedmineSensei::ModelCatalog` | Reads the provider's `/models` list for the settings page. |
| `RedmineSensei::LocaleReport` | Compares a locale file against `en.yml` for translators and CI. |
| `SenseiMcpController` | JSON-RPC 2.0 surface over the same models and `Applier`; no second code path. |
| `SenseiRule`, `SenseiProposal`, `SenseiRun`, `SenseiAuditEntry` | Persistence. |
| `SenseiSkill`, `SenseiSkillProject` | Database skills and which project may use each one. |
| `SenseiIndexEntry` | One embedded record (issue, comment, wiki page) with its JSON vector. |
| `SenseiChat`, `SenseiChatMessage` | One conversation per user per project and its turns. |
| `SenseiUsage` | Calls and tokens per user per day, for the per-user quota. |

## Request flow

```mermaid
sequenceDiagram
    autonumber
    participant U as User
    participant R as Redmine
    participant D as Dispatcher
    participant J as AnalyzeIssueJob
    participant A as Analyzer
    participant P as Provider
    participant Po as Policy
    participant DB as sensei_*

    U->>R: save issue
    R->>D: after_create_commit / after_update_commit
    D->>D: enabled? · suppressed? · relevant? · rule exists?
    D->>J: perform_later(issue_id, event)
    J->>A: one analysis per matching rule
    A->>DB: SenseiRun(status=running)
    A->>P: chat(messages, schema)
    P-->>A: JSON (or an error, recorded as failed)
    A->>Po: filter(changes)
    Po-->>A: accepted / rejected / errors
    A->>A: second pass (optional) → keep or drop
    A->>DB: SenseiProposal(pending, confidence)
    A->>DB: SenseiAuditEntry(proposed)
    A->>DB: auto-apply? (safe fields, above the confidence floor)
```

Review and write:

```mermaid
sequenceDiagram
    autonumber
    participant Rv as Reviewer
    participant C as Controller
    participant Ap as Applier
    participant I as Issue
    participant DB as sensei_*

    Rv->>C: POST /sensei_proposals/:id/approve
    C->>Ap: apply!(user: reviewer)
    Ap->>DB: proposal pending? · issue exists?
    Ap->>I: may the reviewer edit it?
    Ap->>I: changed since the baseline?
    alt changed
        Ap->>DB: status = stale, nothing written
    else unchanged
        Ap->>I: safe_attributes = changes, save
        Ap->>DB: status = applied, applied_payload, audit(applied)
    end
```

Proposal lifetime:

```mermaid
stateDiagram-v2
    [*] --> pending: model + policy
    pending --> applied: approve, issue unchanged
    pending --> stale: issue edited first
    pending --> rejected: reject with a reason
    applied --> reverted: revert, issue unchanged
    rejected --> [*]: pruned after retention
    stale --> [*]: pruned after retention
    reverted --> [*]
```

Data model:

```mermaid
erDiagram
    sensei_rules ||--o{ sensei_proposals : "may produce"
    sensei_rules ||--o{ sensei_runs : "records"
    sensei_proposals ||--o{ sensei_audit_entries : "explains"
    sensei_proposals }o--|| issue : "targets (logical, no FK)"
    sensei_runs }o--|| issue : "targets (logical, no FK)"

    sensei_rules {
        int id PK
        string name
        int project_id "null = all projects"
        string trigger_event
        text allowed_fields "JSON array"
        int daily_call_limit
        int daily_token_limit
        int stale_days
        int cooldown_days
        boolean enabled
        boolean auto_apply
        int author_id
    }
    sensei_proposals {
        int id PK
        int rule_id FK
        int issue_id
        int project_id
        string status
        text changes_payload
        text baseline_payload
        text applied_payload
        text confidence_payload
        int min_confidence
        string rejection_reason
        string model
        int reviewed_by_id
        datetime applied_on
    }
    sensei_runs {
        int id PK
        int rule_id FK
        int issue_id
        string status
        string model
        text details_payload
        text error_message
        datetime created_at
    }
    sensei_audit_entries {
        int id PK
        int proposal_id FK
        int user_id
        string action
        text details_payload
        datetime created_at
    }
```

## Assistant flow

The Ask panel reuses the pieces above rather than adding a second pipeline:

```mermaid
sequenceDiagram
    autonumber
    participant U as User
    participant C as SenseiChatController
    participant S as ChatService
    participant Re as Retriever
    participant P as Provider
    participant Po as Policy
    participant DB as sensei_*

    U->>C: POST question
    C->>C: use_sensei_chat · ai_first?
    C->>S: ask(question)
    S->>DB: SenseiUsage (quota check, then record)
    S->>Re: search(question, identity: user, project:)
    Re->>Re: Issue.visible first, cosine second
    Re-->>S: hits the user may read
    S->>P: chat(system + records + history)
    P-->>S: {"answer": "...", "proposal": {...}}
    S->>Po: filter(proposal.changes)
    Po-->>S: accepted only
    S->>DB: SenseiChatMessage + optional pending SenseiProposal
    S-->>C: answer, citations
    C-->>U: cited answer
```

Two properties fall out of that shape and are asserted in
`test/unit/safety_invariants_test.rb`: the answer can cite only records the user
may read, and the only thing that can be written is a proposal a person still has
to approve.

### Streaming

`POST /projects/:project_id/sensei_chat/stream` is the same exchange with the
socket held open:

```
client ──POST──▶ SenseiChatController#stream   (ActionController::Live)
                      │
                      ├─ ChatService#ask_streaming
                      │     ├─ LlmClient#chat_stream ──▶ provider (stream: true)
                      │     │        each delta ──▶ AnswerExtractor ──▶ event: delta
                      │     └─ JsonReader on the finished body ──▶ stored message
                      └─ event: done  {answer, citations, proposal_id}
```

`AnswerExtractor` is the only piece that exists for streaming: the reply is a JSON
object, so the deltas are scanned once and only the characters of the `answer`
string are forwarded. The extractor never decides what is stored — `JsonReader`
parses the complete body — so a parsing mistake costs a shorter preview, not a
wrong answer. `ChatService#complete` is shared by both paths, so a streamed answer
and a blocking one produce the same rows, the same citations and the same
proposal. A streamed reply carries no usage block, so the call is counted in the
per-user quota and its tokens are not.

## Determinism boundary

The model is treated as an untrusted proposal source. `Policy` is the boundary:

- only fields listed on the rule can pass, intersected with
  `RedmineSensei::FIELDS`;
- ids are resolved against `IssuePriority`, `IssueStatus`, the project's
  trackers and `Project#assignable_users`;
- text fields are normalised and length-checked against the validator that
  Redmine itself declares on `Issue#subject`;
- a value equal to the current one is dropped, so no-op proposals never appear.

Nothing in `Policy` raises on bad input; it returns accepted values, rejected
fields and errors separately, and the caller records all three.

## Data model

Fifteen tables. No foreign keys to core tables, on purpose: a plugin should not
add constraints to tables it does not own, and Redmine's own cascades differ
between supported databases.

The four original tables carry the pipeline. The rest are auxiliary — losing any
one of them costs convenience, never a review decision — with one exception:
`sensei_project_budgets`, added later, is load-bearing for the projects it names.

### `sensei_rules`

| Column | Type | Notes |
| --- | --- | --- |
| `name` | string | Required |
| `project_id` | integer | `NULL` means every project |
| `trigger_event` | string | `issue_created`, `issue_updated` or `issue_scheduled` |
| `instruction` | text | Operator's task for the model |
| `allowed_fields` | text | JSON array of field names |
| `daily_call_limit` | integer | Per-rule call budget for today; 0 defers to the plugin setting |
| `daily_token_limit` | integer | Per-rule token budget for today; 0 defers to the plugin setting |
| `stale_days` | integer | `issue_scheduled` only: how long since `updated_on` a candidate must be |
| `cooldown_days` | integer | `issue_scheduled` only: skip an issue that already has a proposal from this rule |
| `enabled` | boolean | Default true |
| `auto_apply` | boolean | Default false |
| `kind` | string | `field_edit`, `note`, `report` or `classification`; defaults to `field_edit` |
| `target_type` | string | `issue` (default) or `project`: what the rule writes to. A project rule may only allow `name`, `description` and `pcf_<id>` fields |
| `skill_key` | string | Optional binding to a registered skill; indexed |
| `version` | integer | Default 1 |
| `tools_payload` | text | JSON array of read-only tool names the analysis may call |
| `inputs_payload` | text | JSON object of inputs for an on-demand run |
| `author_id` | integer | Creator, used as the actor for auto-apply |
| `created_at`, `updated_at` | datetime | |

### `sensei_proposals`

| Column | Type | Notes |
| --- | --- | --- |
| `rule_id`, `issue_id`, `project_id` | integer | `issue_id` and `project_id` are required |
| `status` | string | `pending`, `applied`, `rejected`, `reverted`, `stale` |
| `changes_payload` | text | JSON of accepted changes |
| `baseline_payload` | text | JSON of values before the change |
| `applied_payload` | text | JSON of values after the change |
| `rationale` | text | Model's explanation |
| `model`, `prompt_tokens`, `completion_tokens` | | Copied from the run |
| `confidence_payload` | text | JSON: field name to percentage, as reported by the model |
| `min_confidence` | integer | Lowest of those percentages, indexed so the queue is ordered in SQL |
| `rejection_reason` | string(32) | `wrong_value`, `bad_wording`, `hallucinated`, `not_needed`, `other`, or `NULL` |
| `reviewed_by_id`, `applied_by_id`, `reverted_by_id` | integer | Actors |
| `applied_on`, `reverted_on` | datetime | |
| `target_type` | string | `issue` or `project`; copied from the rule, so a proposal has exactly one write target |
| `output_kind` | string | Defaults to `field_edit`; a proposal may carry a note, a report or a classification |
| `output_payload` | text | JSON for that output |

### `sensei_runs`

`status` (`running`, `succeeded`, `failed`, `skipped`), `model`,
`prompt_tokens`, `completion_tokens`, `latency_ms`, `error_message`,
`details_payload` (JSON: `skipped`, `errors`, `duplicate_of`, `fields`, `error`),
`project_id` (set at creation, so a project budget counts a project-target run that
has no issue), `prompt_text` (the archived message list, only when `store_prompts`
is on, capped at 64 000 characters), `created_at`. Diagnostics only, and the only
table `Pruner` deletes freely.

### `sensei_project_budgets`

`project_id` (unique), `daily_call_limit`, `daily_token_limit`, timestamps. Absent
means the project inherits the plugin budget; both numbers at 0 means the same, so
an empty row cannot become an allow-all. `Budget` checks it before the rule and
plugin ceilings.

Every other table in this section is auxiliary; this one is load-bearing only when a
row exists.

### `sensei_audit_entries`

`proposal_id`, `user_id`, `action`, `details_payload`, `created_at`.
Append-only: there is no code path that updates or deletes a row except
`Pruner`, and `Pruner` only removes rows belonging to proposals it removes.

### `sensei_skills`

`key` (unique), `label`, `description`, `kind`, `instruction`, `tools_payload`,
`examples_payload`, `read_only`, `enabled`, timestamps. Code skills never touch
this table; the registry merges both sources and keeps the code skill when a key
collides.

### `sensei_skill_projects`

`project_id`, `skill_key`, unique on the pair. A row is the permission to use a
skill in a project; no row means not enabled, and `SkillRunner` refuses a skill
that has no row for the issue's project.

### `sensei_index_entries`

`kind` (`issue`, `comment`, `wiki`), `record_id`, `issue_id`, `project_id`,
`title`, `snippet`, `model`, `source_updated_on`, `vector` (JSON text, so no
database extension is needed), `dimensions`. Unique on
(`kind`, `record_id`, `model`). `project_id` and `issue_id` exist so a query can
be filtered *before* any vector is compared.

### `sensei_chats` and `sensei_chat_messages`

One conversation per (`project_id`, `user_id`), and its messages with `role`,
`content`, `citations_payload` and an optional `proposal_id`. Kept apart from
issue journals on purpose: model output must not enter the audit trail of an
issue nobody approved.

### `sensei_usages`

`user_id`, `day`, `calls`, `prompt_tokens`, `completion_tokens`, unique on
(`user_id`, `day`). Chat spend follows people, so the per-rule budget cannot
answer "what does this cost per person"; this table can.

### `sensei_embeddings`

`issue_id`, `model`, `source_updated_on`, `vector`, `dimensions`, unique on
(`issue_id`, `model`).
Caches one embedding per issue so a re-analysis does not pay for the same text
twice.

## Failure modes

| Failure | Result |
| --- | --- |
| Provider unreachable / timeout | `SenseiRun(failed)` with the exception class; no proposal. |
| 429 or 5xx | One retry after 1s; still failing → `SenseiRun(failed)`. |
| 4xx | No retry; `SenseiRun(failed)` with the provider's message preview. |
| Reply is not JSON | `SenseiRun(failed)`, reason recorded. |
| Reply valid but nothing survives `Policy` | `SenseiRun(skipped)` with the reasons. |
| Pending limit reached | `SenseiRun(skipped)`; no model call. |
| Issue edited after proposal | `StaleError`; proposal marked `stale`; nothing written. |
| Reviewer lacks permission | `ApplyError`; proposal stays `pending`. |
| Field dropped by workflow/rbac | `ApplyError` naming the fields; nothing written. |
| Job raises | Logged with rule and issue ids, then re-raised so the queue records it. |

## Concurrency

- Applying takes no long lock. `Applier` re-reads the issue and compares it to
  the recorded baseline immediately before writing, which is what makes a
  concurrent edit safe: the second writer loses and the proposal goes stale.
- Two analyses of the same issue can in theory run at once (two workers picking
  up two events) and each may create a proposal. The pending limit reduces this
  window but is not a mutex; duplicates are visible to the reviewer, who
  approves one and rejects the other.
- Job idempotency is per event: nothing retries an analysis on its own.

## Custom fields

A field named `cf_<id>` is an issue custom field, matching Redmine's own
parameter naming. Three places understand it:

- `Policy` resolves the field, normalises the value by format and validates it
  with `custom_field.format.validate_custom_value` — the same check Redmine runs
  on save.
- `Applier` moves those values into `safe_attributes['custom_field_values']`,
  keyed by id as a string, which is the bucket Redmine filters against
  `editable_custom_field_values`. The acceptance check uses that same list, so a
  field the writer may not edit fails the apply instead of being dropped.
- `Analyzer` sends the current value and, for list and enumeration fields, the
  possible values, so the model chooses one that exists.

Comparison of change and of staleness uses `RedmineSensei.comparable_value`,
which sorts arrays: multi-value custom fields do not come back in a stable order.

## Scheduling

`SenseiRule#trigger_event` can be `issue_scheduled`. `ScheduledSweepJob` walks
those rules and, per rule, selects candidates with `Issue.visible(rule.author)`,
open state, `updated_on <= stale_days.ago`, restricted to the rule's project (or
to projects with the Sensei module for a global rule), and excluding issues that
already have a proposal from that rule within `cooldown_days`. It stops at the
batch limit. The rake task and the rules-page button both queue this one job; no
in-process timer exists, so a missed cron entry simply means no sweep.

## Deduplication

Before a proposal is stored, the analyzer compares the accepted changes with the
pending proposals of the same rule and issue. An exact match is recorded as a
skipped run naming the existing proposal, so a reviewer never sees the same
change twice and a second approval cannot duplicate the journal entry.

## Budgets

`Budget.check(rule)` is called before every provider request. It counts runs
with a counted status in the current day — `skipped` is not counted because no
request was made — for the rule when the rule has its own limit, otherwise for
the whole plugin. A rule limit of 0 defers to the plugin setting, and 0 there
means unlimited. Exceeding either limit records a `skipped` run with the reason
and returns without calling the provider.

## Context providers

Another plugin can contribute a section to the prompt without touching Sensei:

```ruby
RedmineSensei.register_context_provider(:customer_sla) do |issue, rule|
  "SLA: #{issue.custom_field_value(12)}"
end
```

Each block receives the issue and the rule and returns text, or nil to add
nothing. A raising provider is logged and skipped — one bad contributor cannot
cost the analysis. Redmine re-runs plugin initializers on every reload in
development, so a plugin that registers a block should also be able to
re-register it; nothing here holds a reference across reloads except the block
itself, which is why the registry is reset rather than merged
(`RedmineSensei.reset_context_providers!`).

## Dry run

`dry_run` is enforced in `Applier#apply!`, not only around auto-apply: with it
on, no code path writes to an issue. Revert is still allowed, because it only
undoes a write that must have happened before dry run was enabled.

## MCP

`SenseiMcpController` is a JSON-RPC 2.0 surface, not a second implementation: it
calls the same `Applier` and proposal model as the HTML controllers, and checks
`view_sensei_proposals` / `review_sensei_proposals` per proposal. It is disabled
unless `mcp_enabled` is on, refuses anonymous callers, and answers with JSON even
when unauthenticated so a client does not receive an HTML login page. Its
internal method is named `dispatch_rpc` because `dispatch` is ActionController's
own private entry point. The full set of rules for a plain-LLM endpoint:
`ai_chat` is listed and callable only while `mcp_chat_enabled` is on, checks
`use_sensei_chat`, counts the call in `SenseiUsage`, and maps `LlmClient` errors
to a JSON-RPC error instead of an internal one.

`SenseiMcpSettingsController` holds what cannot live in Redmine's settings form:
`token` returns a fresh value for `settings[mcp_server_token]` without saving it,
and `export` renders `RedmineSensei::McpSettingsXml` — the saved server-mode
settings, token included, as a downloadable XML file. The token is accepted by
`SenseiMcpController#bearer_token_user` on the same footing as an OAuth access
token.

## Semantic context

Opt-in, and deliberately outside the database: vectors live in
`sensei_embeddings` as JSON text, one row per issue and model, keyed on
`updated_on` so an edited issue is re-embedded and an untouched one costs
nothing. Similarity is cosine, computed in Ruby over at most 500 candidates in
the same project, visible to the rule's author.

Two uses, one lookup:

- Open neighbours above the threshold are shown on the proposal as possible
  duplicates, with their score. Sensei never creates a Redmine `duplicates`
  relation by itself — that is a human decision with its own audit trail.
- All neighbours above the threshold are pasted into the prompt as similar
  issues, which is what makes the model answer in the vocabulary of this project.

Every failure path is silent by design: no embedding model, no endpoint, a
provider without `/embeddings`, mismatched dimensions or a network error all
mean the analysis simply runs without semantic context.

## Evaluation harness

`redmine_sensei:evaluate` replays recorded model answers from a YAML file
through the real pipeline — prompt assembly, policy, duplicate check, confidence,
second pass — and asserts the outcome per case. It does not call a provider:
every case carries the JSON a model once returned.

That measures the deterministic half of the system, which is the half that
breaks silently when the policy or the prompt scaffolding changes. Cases live in
`test/fixtures/evaluation/cases.yml` and run in CI after the test suite.

## AI-first invariants

Each invariant below is asserted by one test in
`test/unit/safety_invariants_test.rb`, so a change that relaxes it fails in CI
rather than in production.

| # | Invariant | Test |
| --- | --- | --- |
| 43 | A skill cannot widen the field whitelist of the rule it runs under | `test_a_skill_cannot_widen_the_rule_whitelist` |
| 44 | No AI-first surface writes to an issue; a suggestion is a pending proposal | `test_a_chat_proposal_never_writes_to_the_issue` |
| 45 | A tool cannot read past the identity the run belongs to | `test_a_tool_cannot_read_an_invisible_issue` |
| 46 | An unknown tool cannot be registered or executed, and a writing tool is refused | `test_an_unknown_tool_cannot_be_called_or_registered`, `test_a_writing_tool_is_refused_at_execution` |
| 47 | Default mode cannot reach an AI-first surface | `test_default_mode_hides_every_ai_first_capability`, `test_the_layout_hook_emits_nothing_on_an_unrelated_page_when_default` |
| 48 | Sensei does not mount on another plugin's hook | `test_sensei_does_not_mount_anything_on_the_body_bottom_hook` |
| 49 | Retrieval never crosses the project boundary | `test_retrieval_never_crosses_the_project_boundary` |
| 50 | Record content is sent as data, never merged into the instructions | `test_record_content_is_never_part_of_the_instructions` |

The gates are layered, not interchangeable. A request to the Ask panel is
checked against `use_sensei_chat`, then against the mode, then against the
project module; retrieval is filtered by `Issue.visible` before any vector is
compared; and every proposal still passes `Policy` before it is stored.

## Two write targets

A rule declares `target_type`. `Policy` resolves the target from the rule, never
from the field names, and `Applier` branches on the proposal's own `target_type`,
so the two cannot disagree:

| | Issue target | Project target |
| --- | --- | --- |
| Fields | `subject`, `description`, the id fields, `cf_<id>` | `name`, `description`, `pcf_<id>` |
| Permission | `Issue#editable?` / role rules via `safe_attributes` | `edit_project` |
| Stale check | Issue attributes versus `baseline` | Project attributes versus `baseline` |
| Journal | A note is written | None; the audit entry is the record |
| Auto-apply | Possible, limited to description/priority/assignee | Never |

`pcf_` exists so a project field id can never be mistaken for an issue field id —
sharing `cf_` would make the same number mean two different columns.

## Deliberate non-goals

- No scheduler inside the plugin. Analysis is event-driven; batch analysis, if
  wanted, belongs in a rake task or an external scheduler.
- No custom HTTP server, no separate process, no gem dependencies.
