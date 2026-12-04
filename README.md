# Redmine Sensei

**Auditable AI automation for Redmine.** A language model proposes changes to an
issue, a deterministic policy filters them, a person approves, and the change is
written through Redmine's own permission and workflow rules — with before/after
values recorded so it can be reverted.

Version 1.0.0 · Redmine 6.0+ · MIT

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
- **Stale detection**: an approval cannot overwrite an edit made after the
  proposal.
- **Runs page** with status, model, tokens, latency and error per call, filterable by
  status and by rule.
- **REST API** for scripts and other systems.
- **Retention**: `redmine_sensei:prune` bounds diagnostics; applied proposals are
  kept forever.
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

```sh
cd /path/to/redmine
git clone https://github.com/Arean82/redmine_sensei.git plugins/redmine_sensei
bundle install
bundle exec rake redmine:plugins:migrate NAME=redmine_sensei RAILS_ENV=production
```

Restart Redmine. The plugin is disabled until an administrator configures it.

Without git, download the release archive from
[Releases](https://github.com/Arean82/redmine_sensei/releases) and unpack it as
`plugins/redmine_sensei`, then run the two commands above.

## Upgrade

```sh
cd /path/to/redmine
git -C plugins/redmine_sensei pull
bundle exec rake redmine:plugins:migrate NAME=redmine_sensei RAILS_ENV=production
```

Restart Redmine. Settings added in a newer version appear with their defaults;
stored values are not touched.

## Uninstall

```sh
cd /path/to/redmine
bundle exec rake redmine:plugins:migrate NAME=redmine_sensei VERSION=0 RAILS_ENV=production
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
| Model | — | Model name the provider expects |
| Temperature | 0.2 | Clamped to 0.0–2.0; invalid values fall back |
| Request timeout | 60 s | Per call |
| Max pending proposals per issue | 3 | Further analysis is skipped above this |
| Retention | 90 days | Used by `redmine_sensei:prune` |

Prefer the environment variable for the key: Redmine stores settings in the
database, where they end up in dumps and backups.

```sh
REDMINE_SENSEI_API_KEY=sk-... # set for the web and worker processes
```

## Rules

**Administration → Sensei rules.** A rule is:

- a **project**, or all projects;
- a **trigger**: `issue_created`, or `issue_updated` with a governed field
  changed;
- the **fields the model may change**: any of `subject`, `description`,
  `priority_id`, `assigned_to_id`, `tracker_id`, `status_id` (at least one);
- an **instruction** describing what to look for;
- **auto-apply**, honoured only when every proposed value is limited to
  `description`, `priority_id` or `assigned_to_id`.

The rules page shows pending proposal counts and the last run status per rule.

## Permissions

Enable the **Sensei** module per project (**Project → Settings → Modules**) and
grant permissions to roles (**Administration → Roles and permissions**):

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
```

Redmine's REST API must be enabled; authenticate with `X-Redmine-API-Key` or the
`key` parameter. Permissions and visibility are the same as in the web
interface. Errors are `409` for a stale proposal and `422` for a refused write.

## Operations

- **Queue.** Analysis runs in `RedmineSensei::AnalyzeIssueJob` on the default
  queue. A worker must be running, or proposals will simply appear later.
- **Retention.** `rake redmine_sensei:prune` deletes runs and never-applied
  proposals older than the retention setting. Schedule it daily.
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
| `lib/redmine_sensei/policy.rb` | Deterministic validation of proposed changes |
| `lib/redmine_sensei/analyzer.rb` | Prompt building, provider call, proposal storage |
| `lib/redmine_sensei/applier.rb` | The only writer: apply and revert |
| `lib/redmine_sensei/llm_client.rb` | OpenAI-compatible client with one retry on 429/5xx |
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
- Changelog entries go in `CHANGELOG.md` under an unreleased heading.

## License

MIT — see [LICENSE](LICENSE). Copyright © 2026 Arean Narrayan.
