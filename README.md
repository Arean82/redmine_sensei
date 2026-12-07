# Redmine Sensei

**Auditable AI automation for Redmine.** A language model proposes changes to an
issue, a deterministic policy filters them, a person approves, and the change is
written through Redmine's own permission and workflow rules — with before/after
values recorded so it can be reverted.

Version 1.4.1 · Redmine 6.0+ · MIT

[Repository](https://github.com/Arean82/redmine_sensei) ·
[Issues](https://github.com/Arean82/redmine_sensei/issues) ·
[Releases](https://github.com/Arean82/redmine_sensei/releases) ·
[Changelog](CHANGELOG.md)

---

## Why this exists

Plenty of Redmine AI plugins add a chat box. Sensei is not one. It is built for
the question a tracker owner actually asks: *"If I let a model touch my issues,
what could go wrong, and what would I have to show afterwards?"*

The answer is the design:

- the model never writes. It only proposes;
- every proposal is filtered against the rule and against Redmine's own data
  before it is stored;
- a named person approves, and Redmine's permissions decide whether the write is
  allowed;
- every decision is recorded, with the values before and after;
- an applied change can be reverted while the issue still matches what was
  written.

If your priority is a conversational assistant, use one of the chat plugins. If
your priority is *automation you can audit*, this is the shape.

## How it works

```
issue saved ──► rule matches ──► model proposes JSON
                                      │
                                      ▼
                 Policy: whitelist · id validation · no-op removal
                                      │
                                      ▼
                          proposal (pending)
                                      │
                     ┌────────────────┴────────────────┐
                     ▼                                 ▼
             reviewer approves                  reviewer rejects
                     │
                     ▼
   Issue#safe_attributes= as the reviewer · workflow enforced by Redmine
                     │
                     ▼
        audit (before / after) ──► revert, if the issue is unchanged
```

Every step is recorded in `sensei_runs` (the model call) and
`sensei_audit_entries` (what was proposed, applied, rejected, reverted, refused).

## Features

- **Rules** per project or global, fired on issue creation or on governed
  updates. A comment that changes nothing governed does not call the model.
- **Deterministic policy** between the model and the database: field whitelist,
  ids resolved against priorities, statuses, project trackers and assignable
  principals, subjects length-checked, no-ops dropped.
- **Human review** on the issue page and in a project list, with rationale and a
  side-by-side view of the proposed values.
- **Audit trail** with actor and before/after values for every decision.
- **Revert** an applied change while the issue still matches what was written.
- **Optional auto-apply**, limited to description, priority and assignee;
  anything that touches subject, tracker or status always waits for a person.
- **Issue custom fields**, addressed as `cf_<id>`, validated with the field's own
  format, offered as checkboxes on the rule form and rendered readably in review.
- **Bulk review**: select several pending proposals and approve or reject them in
  one action; each one is authorised and applied on its own, with a per-item
  failure list.
- **Budgets**: a daily call and token limit, plugin-wide or per rule. Analysis is
  skipped with a visible reason once the allowance is spent.
- **Scheduled trigger**: a rule can sweep issues that have not moved in N days,
  with a per-issue cooldown, from cron or from a button on the rules page.
- **Before/after view** and **per-field outcome** on the runs page: a reviewer
  sees the previous value next to the proposed one, and an administrator sees
  which field the policy dropped and why.
- **Deduplication**: the same rule proposing the same values twice does not queue
  a second proposal.
- **Rejection reasons** from a fixed set, aggregated for the last 30 days on the
  rules page, so a rule that keeps failing the same way is visible.
- **Translatable UI**: every user-facing string is a locale key, and a test
  verifies the locale file parses, has no duplicate keys, and defines every key
  the code uses.
- **Stale detection**: an approval cannot overwrite an edit made after the
  proposal.
- **Runs page** with status, model, tokens, latency and error per call, filterable by
  status and by rule.
- **REST API** for scripts and other systems.
- **Retention**: `redmine_sensei:prune` bounds diagnostics; applied proposals are
  kept forever.
- **Dry run** stops every write, and **global instructions** append house style
  to every prompt. Other plugins can add prompt context with
  `RedmineSensei.register_context_provider`.
- **Model detection.** The settings page can read the provider's `/models`
  endpoint, so model names are not baked into the plugin.
- **No gem dependencies.** Nothing is added to the host bundle.

## Requirements

| Component | Requirement |
| --- | --- |
| Redmine | 6.0 or later (declared); the suite is verified on 7.0.3 / Rails 8.1.4 |
| Ruby | 3.2 or later (as required by the host Redmine) |
| Provider | Any OpenAI-compatible `/chat/completions` endpoint |
| Queue | ActiveJob with a running worker (Redmine's default production setup) |
| Database | Any Redmine-supported database |

The migrations are written as `ActiveRecord::Migration[6.1]` and the code avoids
APIs newer than Redmine 6.0, but 6.x itself has not been exercised here — treat
the declared floor as the supported floor and the tested version as the
reference.

## Installation

Run every command from the Redmine root — the directory that contains `bin/rails`
and `plugins/`. The plugin adds no gems, so `bundle install` is only needed if
your bundle has never been installed.

```sh
cd /path/to/redmine

git clone https://github.com/Arean82/redmine_sensei.git plugins/redmine_sensei

# One migration run per environment you actually use.
RAILS_ENV=production  bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei
RAILS_ENV=development bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei
```

Restart the application (and the job worker) afterwards. The plugin is disabled
until an administrator configures it.

Without git, download the archive from
[Releases](https://github.com/Arean82/redmine_sensei/releases), unpack it as
`plugins/redmine_sensei`, then run the two migrate commands above.

### Verify

```sh
RAILS_ENV=production bin/rails runner \
  'puts RedmineSensei::VERSION; puts (SenseiRule.column_names & %w[daily_call_limit daily_token_limit stale_days cooldown_days]).inspect'
```

The version must match this README, and the array must list all four columns.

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

## Upgrade

```sh
cd /path/to/redmine

git -C plugins/redmine_sensei pull

RAILS_ENV=production  bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei
RAILS_ENV=development bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei
```

Restart the application and the job worker. Settings added by the new version
appear with their defaults; stored values are untouched. Skipping the development
line is fine if you do not run that environment.

## Uninstall

```sh
cd /path/to/redmine

RAILS_ENV=production  bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei VERSION=0
RAILS_ENV=development bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei VERSION=0

rm -rf plugins/redmine_sensei
```

Then restart Redmine.

The migration down **drops all four tables**, including `sensei_proposals` and
`sensei_audit_entries` — the record of what was changed and how to undo it. If
that record matters, export it first:

```sh
pg_dump -t 'sensei_*' "$REDMINE_DATABASE" > sensei_backup.sql
```

Before removing the directory, optionally disable the **Sensei** module on each
project (**Project → Settings → Modules**) so no project keeps a module whose
permissions no longer exist. Role permissions for `view_sensei_proposals`,
`review_sensei_proposals` and `run_sensei_analysis` disappear with the plugin;
the rows left in the roles table are inert.

Nothing else is written outside the database — there are no files, assets or gems
to clean up.

## Configuration

**Administration → Plugins → Redmine Sensei → Configure**

| Setting | Default | Meaning |
| --- | --- | --- |
| Enable Sensei | off | Master switch |
| API endpoint | — | Base URL such as `https://api.example.com/v1`, or the full `/chat/completions` URL |
| API key | — | Sent as `Authorization: Bearer …`; `REDMINE_SENSEI_API_KEY` wins when set |
| Model | — | Provider's model id. Press **Detect models** to fill the suggestions from the provider; typing a name always works |
| Temperature | 0.2 | Clamped to 0.0–2.0; invalid values fall back |
| Request timeout | 60 s | Per call |
| Max pending proposals per issue | 3 | Further analysis is skipped above this |
| Daily call limit | 0 (off) | Provider calls per day across the plugin; a rule may set its own |
| Daily token limit | 0 (off) | Prompt + completion tokens per day across the plugin |
| Recent comments in the prompt | 5 | How many comments accompany the issue; only ones the rule's author may read |
| Additional system instructions | — | Appended to every prompt, for house style |
| Dry run | off | Nothing is written to an issue, auto-apply or approval; proposals are still created |
| Retention | 90 days | Older runs and never-applied proposals are pruned; **Prune now** runs it immediately |

Prefer the environment variable for the key: Redmine stores settings in the
database, where they end up in dumps and backups.

```sh
REDMINE_SENSEI_API_KEY=sk-... # set for the web and worker processes
```

## Providers

Sensei speaks one protocol: `POST {endpoint}/chat/completions` with
`Authorization: Bearer`. The model name is never hardcoded, and the settings page
can ask the provider which models it offers.

| Provider | Endpoint | Auth | Model list |
| --- | --- | --- | --- |
| OpenAI | `https://api.openai.com/v1` | Bearer | Yes |
| OpenRouter | `https://openrouter.ai/api/v1` | Bearer | Yes |
| Groq | `https://api.groq.com/openai/v1` | Bearer | Yes |
| Together | `https://api.together.xyz/v1` | Bearer | Yes |
| Fireworks | `https://api.fireworks.ai/inference/v1` | Bearer | Yes |
| DeepSeek | `https://api.deepseek.com/v1` | Bearer | Yes |
| Mistral | `https://api.mistral.ai/v1` | Bearer | Yes |
| xAI (Grok) | `https://api.x.ai/v1` | Bearer | Yes |
| Ollama | `http://localhost:11434/v1` | any non-empty string | Yes |
| vLLM / LM Studio / llama.cpp | `http://host:8000/v1` | any non-empty string | Yes |
| Gemini | `https://generativelanguage.googleapis.com/v1beta/openai` | Bearer | Often; type the name if detection fails |
| Claude | `https://api.anthropic.com/v1` | Bearer | Often; type the name if detection fails |
| Azure OpenAI | `https://<res>.openai.azure.com/openai/deployments/<dep>?api-version=…` | Bearer (Entra token) | No — deployment names, type it |
| AWS Bedrock | — | — | Not compatible; front it with LiteLLM |

Two caveats worth knowing before choosing:

- **Claude's compatibility layer is labelled by Anthropic as intended for testing
  and comparison, not as a long-term production interface.** It works here; for
  production Claude, put LiteLLM in front of the native API.
- **Azure rejects the `api-key` header.** Sensei sends `Authorization: Bearer`,
  so Azure needs an Entra ID token. The deployment URL shape is fine because the
  query string (`api-version`) is preserved.

### Model detection

The model field is a normal text input with a suggestion list, so any provider
works even when it cannot be queried:

1. Save the endpoint, key and model settings.
2. Press **Detect models** next to the field. Sensei calls
   `GET {endpoint}/models` server-side (the key never reaches the browser), caches
   the result for one hour and lists it in the field's autocomplete.
3. If the provider has no `/models` endpoint, the page shows the provider's own
   error and the field still accepts a typed name.

From the console:

```sh
RAILS_ENV=production bin/bundle exec rake redmine_sensei:models
```

Scripts can use the same data over the API:

```sh
curl -s -H "X-Redmine-API-Key: $REDMINE_KEY" \
  https://redmine.example.com/sensei_models.json
# {"models":["...","..."]}
```

The list is a convenience, never a constraint: nothing validates the model name
against it, so a new model works the moment the provider serves it.

## Rules

**Administration → Sensei rules.** A rule is:

- a **project**, or all projects;
- a **trigger**: `issue_created`, `issue_updated` with a governed field changed,
  or `issue_scheduled` with `stale_days` and `cooldown_days`;
- the **fields the model may change**: any of `subject`, `description`,
  `priority_id`, `assigned_to_id`, `tracker_id`, `status_id`, plus any issue
  custom field as `cf_<id>` (at least one);
- an **instruction** describing what to look for;
- **auto-apply**, honoured only when every proposed value is limited to
  `description`, `priority_id` or `assigned_to_id`.

The rules page shows pending proposal counts and the last run status per rule.

## Permissions

Enable the **Sensei** module per project (**Project → Settings → Modules**) and
grant permissions to roles (**Administration → Roles and permissions**):

### Rejecting

A rejection carries a reason from a fixed set — *Wrong value*, *Bad wording*,
*Invented content*, *Not needed*, *Other* — plus an optional note. The rules page
shows how many rejections each reason collected over the last 30 days, which is
the quickest signal that a rule's instruction needs rewriting.

| Permission | Grants |
| --- | --- |
| View Sensei proposals | See proposals on the issue page and in the list |
| Review Sensei proposals | Approve, reject, revert |
| Run Sensei analysis | *Analyze now*, and the API trigger |

Rule management is administrator-only: a rule is global configuration that
decides which fields any project's issues may be changed in.

The cross-project proposal list is administrator-only, because Redmine's
permission model has no global equivalent for a project permission.

## Reviewing

Open an issue: pending proposals appear below the details block, with the
rationale, the proposed values and Approve/Reject buttons. Project members with
the view permission see the same information read-only.

The proposals list adds a checkbox per pending proposal and one action to apply
to everything selected. Each proposal is still checked individually, so an
approval that has become stale is reported and skipped instead of blocking the
rest.

The proposals list (`/sensei_proposals`, or the project tab) filters by status
and shows the rule, fields and time for each proposal. The rules page links to
the runs of each rule. A proposal page shows the
full change set, the audit log, and — for an applied proposal — the revert
button.

## REST API

Full reference with request and response examples: [docs/API.md](docs/API.md).

```
GET  /sensei_proposals.json
GET  /sensei_proposals/:id.json
POST /sensei_proposals/:id/approve.json
POST /sensei_proposals/:id/reject.json
POST /sensei_proposals/:id/revert.json
POST /projects/:project_id/sensei/analyze/:issue_id.json
GET  /sensei_models.json            # administrator: list the provider's models
```

Redmine's REST API must be enabled; authenticate with `X-Redmine-API-Key` or the
`key` parameter. Permissions and visibility are the same as in the web
interface. Errors are `409` for a stale proposal and `422` for a refused write.

## Operations

- **Queue.** Analysis runs in `RedmineSensei::AnalyzeIssueJob` on the default
  queue. A worker must be running, or proposals will simply appear later.
- **Scheduled sweep.** `redmine_sensei:triage` queues the sweep; cron it. The
  **Run scheduled sweep now** button on the rules page queues the same job.
  `LIMIT` caps analyses per sweep, defaulting to `scheduled_batch_limit`.
- **Budgets.** `Daily call limit` and `Daily token limit` are counted from
  `sensei_runs` for the current day. When the allowance is spent, analysis is
  skipped and the reason appears on the runs page; nothing is charged.
- **Retention.** **Prune now** on the settings page deletes runs and
  never-applied proposals older than the retention setting and shows when it last
  ran; `rake redmine_sensei:prune` does the same from cron. Applied proposals are
  never deleted.
- **Diagnostics.** `rake redmine_sensei:stats` prints counts per status; the
  runs page shows each call with its error.
- **Logging.** Lines are prefixed with `redmine_sensei:`. Keys are never logged.

Install, upgrade, uninstall, backup, monitoring and a troubleshooting table:
[docs/OPERATIONS.md](docs/OPERATIONS.md).

## Security

Prompt injection, data sent to the provider, key storage, permissions and cost
controls are described in [docs/SECURITY.md](docs/SECURITY.md). In short:

- issue content is untrusted input; model output is untrusted output;
- the policy whitelist and Redmine's `safe_attributes` are the two gates a write
  has to pass;
- the key can stay out of the database;
- only the issue fields listed above and reference names are sent to the
  provider.

## Architecture

Components, sequence, data model and failure modes:
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

| Path | Purpose |
| --- | --- |
| `lib/redmine_sensei/policy.rb` | Deterministic validation of proposed changes, core and custom fields |
| `lib/redmine_sensei/analyzer.rb` | Prompt building, provider call, proposal storage |
| `lib/redmine_sensei/applier.rb` | The only writer: apply and revert |
| `lib/redmine_sensei/budget.rb` | Daily call and token allowances |
| `lib/redmine_sensei/llm_client.rb` | OpenAI-compatible client with one retry on 429/5xx |
| `lib/redmine_sensei/model_catalog.rb` | Reads the provider's model list for the settings page |
| `lib/redmine_sensei/applier.rb` | The only writer; also enforces dry run |
| `lib/redmine_sensei/json_reader.rb` | Extracts the JSON object from a reply |
| `lib/redmine_sensei/dispatcher.rb` | Decides whether a save is worth a model call |
| `lib/redmine_sensei/pruner.rb` | Retention |
| `app/jobs/redmine_sensei/analyze_issue_job.rb` | One job per issue event |
| `app/controllers/` | Proposals, rules, runs, manual analysis |
| `app/views/` | Review UI and settings |

Four tables: `sensei_rules`, `sensei_proposals`, `sensei_runs`,
`sensei_audit_entries`. No foreign keys are added to core tables.

## Tests

The suite is Minitest, run from the Redmine root with the plugin reachable from
the configured plugins directory:

```sh
REDMINE_PLUGINS_DIRECTORY=/path/to/plugins bin/rails test /path/to/plugins/redmine_sensei/test
```

Verified on Redmine 7.0.3 / Rails 8.1.4 / Ruby 3.3.8, where the suite is green
(no failures, errors or skips). It covers the policy, applier (apply, revert,
stale, permission refusal), analyzer, JSON reader, settings, client retries and
error mapping, pruner, dispatcher, the views, and both the HTML and JSON
controllers.

## Limitations

- Issues only. Wikis, projects and time entries are not analyzed.
- Issue custom fields only: project, user and time-entry custom fields are not
  addressable.
- One provider configuration for the whole instance.
- No scheduled or batch analysis; analysis is event-driven or triggered manually.
- No per-project budget or rate limiter.
- English UI strings only.
- No GraphQL layer: Redmine has no GraphQL API, so there is no such layer here.
- Uninstalling drops the audit trail with the tables (see [Uninstall](#uninstall)).

## Contributing

- Keep the model on the proposal side of the boundary. Nothing that parses a
  model reply may write to a Redmine model.
- Add a test to `test/unit` for behaviour and to `test/functional` for a
  controller or view change; run the suite before opening a change.
- Update the document that describes what you changed: this file,
  `docs/ARCHITECTURE.md`, `docs/API.md`, `docs/OPERATIONS.md` or
  `docs/SECURITY.md`.
- Changelog entries go in `CHANGELOG.md` under `## [Unreleased]`, using the
  `Added` / `Changed` / `Deprecated` / `Removed` / `Fixed` / `Security`
  headings. On release, the `Unreleased` heading is renamed to the new version
  with its date.
- Versions follow semantic versioning: **major** for a migration or a break in
  the REST API or stored data, **minor** for backwards-compatible features,
  **patch** for fixes.
- Every release is tagged `vX.Y.Z` on the commit that carries the bump; the tag
  message repeats the changelog heading so the tag list doubles as a release
  index. Bump `RedmineSensei::VERSION` in
  `lib/redmine_sensei.rb` — `init.rb` reads it, so that constant is the version
  Redmine displays — and update the version line at the top of this README in
  the same commit.

## License

MIT — see [LICENSE](LICENSE). Copyright © 2026 Arean Narrayan.
