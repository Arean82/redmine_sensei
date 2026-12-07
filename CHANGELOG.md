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

## [Unreleased]

Nothing yet.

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
