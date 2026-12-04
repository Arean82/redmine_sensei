# Operations

## Install

```sh
cd /path/to/redmine
git clone https://github.com/Arean82/redmine_sensei.git plugins/redmine_sensei   # or copy the directory
bundle install
bundle exec rake redmine:plugins:migrate NAME=redmine_sensei RAILS_ENV=production
```

Restart the application. The plugin adds no gem dependencies, so `bundle
install` only matters if the host Gemfile resolves plugin Gemfiles.

## Configure

**Administration → Plugins → Redmine Sensei → Configure**:

| Setting | Default | Notes |
| --- | --- | --- |
| Enable Sensei | off | Master switch |
| API endpoint | empty | Base URL or full `/chat/completions` URL |
| API key | empty | `REDMINE_SENSEI_API_KEY` wins when set |
| Model | empty | Provider's model name |
| Temperature | 0.2 | Clamped to 0.0–2.0 |
| Request timeout | 60 | Seconds; invalid values fall back |
| Max pending proposals per issue | 3 | Analysis is skipped above this |
| Retention | 90 | Days kept by `redmine_sensei:prune` |

The **Model** field suggests the provider's models: press **Detect models** after
saving the endpoint and key. The list comes from `GET {endpoint}/models`, is
cached for an hour, and is only a suggestion — any model name can be typed.

```sh
bundle exec rake redmine_sensei:models RAILS_ENV=production
```

Then create at least one rule (**Administration → Sensei rules**), enable the
**Sensei** module on a project, and grant the permissions to roles.

## Queue

Analysis runs in an ActiveJob job (`RedmineSensei::AnalyzeIssueJob`) on the
default queue. In production Redmine uses its configured adapter (Sidekiq in a
standard install). Requirements:

- a worker process running;
- the job class must be loadable by the worker (normal for a Rails app);
- if the queue backs up, proposals simply appear later.

To run without a queue, switch the adapter to `:inline` for the host
application. That makes every issue save wait for the provider.

## Retention

Two ways to run the same job:

- **Prune now** on the plugin settings page (administrator only). It deletes,
  reports the counts in a flash message, and records the time next to the
  button. No shell needed.
- `rake redmine_sensei:prune` for cron, where there is no browser.

```sh
bundle exec rake redmine_sensei:prune       RAILS_ENV=production
bundle exec rake redmine_sensei:stats       RAILS_ENV=production
```

`prune` deletes runs and never-applied proposals (rejected, stale) older than
the retention setting, with their audit rows. Applied proposals are never
deleted. Schedule it daily:

```cron
15 3 * * * cd /path/to/redmine && bundle exec rake redmine_sensei:prune RAILS_ENV=production
```

## Monitoring

`redmine_sensei:stats` prints counts per status. The **Sensei runs** page
(`/sensei_runs`, linked from the rules page) shows every call with status,
model, token counts, latency and the error message, filterable by rule and
status. That page is the first place to look when no proposals appear.

Log lines are prefixed with `redmine_sensei:`.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| No proposals at all | Sensei enabled? A rule enabled, matching the project and event? Module enabled on the project? |
| `Sensei is not configured` | Endpoint, model and key all set (or the environment variable). |
| 401/403 from the provider | Wrong key, wrong endpoint path, or model not enabled for the account. |
| Runs show `skipped` | Pending limit reached, or the model proposed nothing that survived `Policy`. The reason is in the run's error message. |
| Proposals exist but nobody sees them | Role lacks `view_sensei_proposals`, or the module is off. |
| Detect models fails | The provider has no `/models` endpoint (Azure, some compat layers). Type the model name; the chat call is unaffected. |
| Approve says the issue changed | The proposal is stale; reject it and let a new one be generated. |
| Nothing happens on issue create | The issue was created by a process that skips callbacks, or the queue has no worker. |

## Upgrade

```sh
cd /path/to/redmine && git -C plugins/redmine_sensei pull
bundle exec rake redmine:plugins:migrate NAME=redmine_sensei RAILS_ENV=production
```

Restart. New settings appear with their defaults without touching the stored
values.

## Uninstall

```sh
bundle exec rake redmine:plugins:migrate NAME=redmine_sensei VERSION=0 RAILS_ENV=production
rm -rf plugins/redmine_sensei
```

Dropping the tables discards the audit trail. Export `sensei_proposals` and
`sensei_audit_entries` first if the record matters.

## Backup

The plugin adds four tables to the Redmine database. A normal database backup is
enough; there are no files to back up.
