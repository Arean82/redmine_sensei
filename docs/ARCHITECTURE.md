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
| `RedmineSensei::Policy` | Deterministic filter between the model and the database. |
| `RedmineSensei::LlmClient` | OpenAI-compatible HTTP client, retries, error mapping. |
| `RedmineSensei::JsonReader` | Extracts the JSON object from a model reply. |
| `RedmineSensei::Applier` | The only code that writes to an issue. |
| `RedmineSensei::Pruner` | Deletes expired diagnostics. |
| `RedmineSensei::Budget` | Daily call and token allowances, counted from runs. |
| `RedmineSensei::ModelCatalog` | Reads the provider's `/models` list for the settings page. |
| `RedmineSensei::LocaleReport` | Compares a locale file against `en.yml` for translators and CI. |
| `SenseiMcpController` | JSON-RPC 2.0 surface over the same models and `Applier`; no second code path. |
| `SenseiRule`, `SenseiProposal`, `SenseiRun`, `SenseiAuditEntry` | Persistence. |

## Request flow

```
User saves an issue
        │
        ▼
IssuePatch (after_create_commit / after_update_commit)
        │  RedmineSensei.dispatch_suppressed? stops loops
        ▼
Dispatcher.issue_saved
        │  enabled? + event relevant? + an enabled rule exists?
        ▼
AnalyzeIssueJob.perform_later(issue_id, event)
        │  ActiveJob: async in production, inline in test
        ▼
Analyzer per matching rule
        │
        ├── SenseiRun(status=running)
        ├── LlmClient.chat(messages) ──► provider
        ├── JsonReader.extract_object
        ├── Policy.filter(changes)
        │        ├── not whitelisted ──► rejected (dropped, recorded)
        │        ├── invalid id/value ──► error   (no proposal)
        │        └── equal to current ──► dropped
        ├── SenseiProposal(status=pending)
        ├── SenseiAuditEntry(action=proposed)
        └── maybe auto-apply (safe fields only)
```

Review:

```
Reviewer opens the issue page or the proposals list
        │
        ▼
POST /sensei_proposals/:id/approve
        │
        ▼
Applier
        ├── pending? ───────────────────────────── no  ──► error
        ├── issue exists? ───────────────────────── no  ──► error
        ├── user may edit this issue? ───────────── no  ──► ApplyError
        ├── issue unchanged since proposal? ─────── no  ──► StaleError, status=stale
        ├── with dispatch suppressed, as the reviewer:
        │      issue.safe_attributes = changes
        │      every field actually accepted? ───── no  ──► ApplyError (no partial write)
        │      issue.save ───────────────────────── invalid ──► ApplyError
        ├── proposal.status = applied, applied_payload = values after
        └── SenseiAuditEntry(action=applied, before, after)
```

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

Four tables. No foreign keys to core tables, on purpose: a plugin should not add
constraints to tables it does not own, and Redmine's own cascades differ between
supported databases.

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
| `rejection_reason` | string(32) | `wrong_value`, `bad_wording`, `hallucinated`, `not_needed`, `other`, or `NULL` |
| `reviewed_by_id`, `applied_by_id`, `reverted_by_id` | integer | Actors |
| `applied_on`, `reverted_on` | datetime | |

### `sensei_runs`

`status` (`running`, `succeeded`, `failed`, `skipped`), `model`,
`prompt_tokens`, `completion_tokens`, `latency_ms`, `error_message`,
`details_payload` (JSON: `skipped`, `errors`, `duplicate_of`, `fields`, `error`),
`created_at`. Diagnostics only, and the only table `Pruner` deletes freely.

### `sensei_audit_entries`

`proposal_id`, `user_id`, `action`, `details_payload`, `created_at`.
Append-only: there is no code path that updates or deletes a row except
`Pruner`, and `Pruner` only removes rows belonging to proposals it removes.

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
own private entry point.

## Deliberate non-goals

- No scheduler inside the plugin. Analysis is event-driven; batch analysis, if
  wanted, belongs in a rake task or an external scheduler.
- No custom HTTP server, no separate process, no gem dependencies.
