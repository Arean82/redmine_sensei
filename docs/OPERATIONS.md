# Operations

## Install

CI runs Redmine 6.1 and 7.0 with the Ruby versions those releases allow: 3.3 and
3.4, plus 4.0 on 7.0. Ruby 3.2 is end-of-life (2026-04-01) and is not tested.

```sh
cd /path/to/redmine   # your Redmine home directory (or cd $REDMINE_HOME)
git clone https://github.com/Arean82/redmine_sensei.git plugins/redmine_sensei   # or copy the directory
```


Restart the application and the job worker. The plugin adds no gem dependencies,
so `bundle install` only matters if the host bundle was never installed.

Run the migration once per environment in use:

```sh
RAILS_ENV=production  bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei
RAILS_ENV=development bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei
```

Verify:

```sh
RAILS_ENV=production bin/rails runner \
  'puts RedmineSensei::VERSION; puts (SenseiRule.column_names & %w[daily_call_limit daily_token_limit stale_days cooldown_days]).inspect'
```

A development run needs the `listen` gem, which Redmine keeps in its
`development` group. If the bundle was installed with
`BUNDLE_WITHOUT=development:test`, `RAILS_ENV=development` aborts with
`Gem::LoadError: listen is not part of the bundle`; install that group
(`bundle config set --local without test && bundle install`) or skip the
development line.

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
RAILS_ENV=production bin/bundle exec rake redmine_sensei:models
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

## Scheduled analysis

A rule whose trigger is `issue_scheduled` is swept by `ScheduledSweepJob`:
issues in its project that have not been updated for `stale_days`, skipping any
issue the rule touched in the last `cooldown_days`. Schedule the sweep from cron:

```cron
30 6 * * * cd /path/to/redmine && RAILS_ENV=production bin/bundle exec rake redmine_sensei:triage   # your Redmine home directory (or $REDMINE_HOME)
```

`LIMIT` caps analyses per sweep; without it, `scheduled_batch_limit` (default 50)
applies. The **Run scheduled sweep now** button on the rules page queues the same
job, which is enough to prove the pipeline before adding cron.

## Project budgets

A project can carry its own daily ceiling at **Project menu → Sensei budget**, under
the `manage_sensei_budget` permission. `Budget` checks it first, then the rule and
plugin limits, so the skip message names the ceiling that actually fired.

| State | Effect |
| --- | --- |
| No row for the project | Inherits the plugin budget, exactly as before the feature existed |
| Row with both numbers 0 | Same as no row — an empty row is not an allow-all |
| Row with a call or token number | That project is capped, and only that project |

The page shows today's calls and tokens from the same `sensei_runs` rows the gate
counts, so it cannot disagree with it. Rows live in `sensei_project_budgets` and go
with the project when it is deleted.

## Prompt archive

Off by default. With **Archive the prompt on every run** on, the exact message list
sent to the provider is stored in `sensei_runs.prompt_text`, capped at 64 000
characters, shown collapsed on the runs screen, and deleted with the run by
`redmine_sensei:prune`.

| Consideration | Detail |
| --- | --- |
| Sensitivity | Holds issue text verbatim, so a database dump carries issue content in a second place |
| Growth | Bounded by the cap per run and by `retention_days` overall |
| Coverage | Every provider call in an analysis, including a multi-agent worker's own prompt and the tool loop's turns |
| Read path | `Prune` needs no change: the column goes with the row |

## Retention

Two ways to run the same job:

- **Prune now** on the plugin settings page (administrator only). It deletes,
  reports the counts in a flash message, and records the time next to the
  button. No shell needed.
- `rake redmine_sensei:prune` for cron, where there is no browser.

```sh
RAILS_ENV=production bin/bundle exec rake redmine_sensei:prune
RAILS_ENV=production bin/bundle exec rake redmine_sensei:stats
```

`prune` deletes runs and never-applied proposals (rejected, stale) older than
the retention setting, with their audit rows. Applied proposals are never
deleted. Schedule it daily:

```cron
15 3 * * * cd /path/to/redmine && RAILS_ENV=production bin/bundle exec rake redmine_sensei:prune   # your Redmine home directory (or $REDMINE_HOME)
```

## Monitoring

`redmine_sensei:stats` prints counts per status. The **Sensei runs** page
(`/sensei_runs`, linked from the rules page) shows every call with status,
model, token counts, latency and the error message, filterable by rule and
status. That page is the first place to look when no proposals appear.

Log lines are prefixed with `redmine_sensei:`.

## Retrieval index

The search page and the Ask panel read from `sensei_index_entries`, which is
built only when asked:

```sh
RAILS_ENV=production bin/bundle exec rake redmine_sensei:index                 # every active project
RAILS_ENV=production bin/bundle exec rake redmine_sensei:index PROJECT=intranet # one project
RAILS_ENV=production bin/bundle exec rake redmine_sensei:search Q="timeout"
```

It costs one embedding call per issue, comment and wiki page, which is why it is a
command and not a callback. Re-run it after a bulk import, after changing the
embedding model, or when answers cite stale text. Changing the embedding model
invalidates nothing automatically: the old rows keep their `model` value and are
simply not compared against the new vectors.

Both the page and the endpoint are AI-first only; in `default` mode they answer
`403` and the index is simply unused.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| No proposals at all | Sensei enabled? A rule enabled, matching the project and event? Module enabled on the project? |
| `Sensei is not configured` | Endpoint, model and key all set (or the environment variable). |
| 401/403 from the provider | Wrong key, wrong endpoint path, or model not enabled for the account. |
| Runs show `skipped` | Pending limit reached, or the model proposed nothing that survived `Policy`. The reason is in the run's error message. |
| Proposals exist but nobody sees them | Role lacks `view_sensei_proposals`, or the module is off. |
| Sweep does nothing | No rule has the `issue_scheduled` trigger, the issues are newer than `stale_days`, or they are inside the cooldown. |
| Runs show `skipped` with "duplicate of proposal" | The same rule already proposed the same values; approve or reject that proposal first. |
| Runs show `skipped` with "daily call limit reached" | The day's allowance is spent. Raise the rule or plugin limit, or wait for the day to roll over. |
| Detect models fails | The provider has no `/models` endpoint (Azure, some compat layers). Type the model name; the chat call is unaffected. |
| Approve says the issue changed | The proposal is stale; reject it and let a new one be generated. |
| Approve says "dry run is enabled" | Turn off **Dry run** in the plugin settings. Proposals can still be rejected while it is on. |
| A proposal cannot be rejected | Only a `pending` proposal can be rejected; `applied` ones are reverted instead. |
| Nothing happens on issue create | The issue was created by a process that skips callbacks, or the queue has no worker. |
| The project menu has no *Ask* entry | The plugin is in `default` mode, the module is off for the project, or the role lacks `use_sensei_chat`. |
| The Ask panel answers 403 | Mode is `default`, or the role lacks `use_sensei_chat`. |
| Search returns nothing | No index was built (`rake redmine_sensei:index`), the query is shorter than two characters, or no embedding model is configured. |
| Test invoke says the skill is not enabled | Enable the skill for that project from the skills screen: a new skill starts in no project. |
| A wiki page answers **404** but everything else works | Look in the log for `Missing partial hooks/_view_wiki_form_bottom`. That is a Deface override from the `additionals` plugin: it inserts a partial into `wiki/edit`, and Redmine turns `MissingTemplate` into a 404 for the whole page. It fires when the override is loaded but the plugin's views are not — typically an isolated test setup, or after a Redmine upgrade changes the `wiki/edit` template digest. Both halves are `additionals`'s, not Sensei's. |
| Wiki editor renders but shows no completion hint | Needs **Enabled**, AI-first mode, and **Use Sensei chat** on the project. The hint only appears after a short pause once the page is over 15 characters. |
| Answers stopped mid-day | The per-user daily question limit is reached (`user_daily_call_limit`). |

## MCP endpoint

Off by default. Enabling **MCP endpoint** in the plugin settings exposes
`POST /sensei_mcp`, a JSON-RPC 2.0 interface with four tools
(`list_proposals`, `get_proposal`, `approve_proposal`, `reject_proposal`). It
authenticates with Redmine API keys and enforces the same project permissions as
the UI, including `review_sensei_proposals` for approve and reject. Disable it
again if no MCP client is in use: it is another network surface.

## Running the suite in isolation

`REDMINE_PLUGINS_DIRECTORY` controls which plugins Redmine **registers**, but it
does not stop Rails from autoloading `plugins/*/app/overrides/**/*.rb` from the
real `plugins/` directory, and `redmine_base_deface` globs that same path
explicitly:

```ruby
# plugins/redmine_base_deface/lib/redmine_base_deface/overrides_loader.rb
Dir.glob("#{plugins_dir}/*/app/overrides/**/*.rb").each { |path| load path }
```

So an isolated run can end up with another plugin's Deface override registered
while that plugin's views are absent — and any override pointing at a partial then
404s the page it decorates. `wiki#edit` is the known case: `additionals` inserts
`hooks/view_wiki_form_bottom`, which resolves normally when `additionals` is
registered, and fails when it is not.

Nothing here affects a normal installation. If you need to test against the full
plugin set, run with the default plugin directory instead of an isolated one.

## Translations

All UI strings live in `config/locales/en.yml` and are read through Redmine's
`l()` helper, so a translation is a new file in that directory (Redmine loads
every `config/locales/*.yml` from a plugin). Redmine's own keys such as
`field_issue` are reused rather than copied.

The test suite enforces the file: it must parse, it must not define a key twice,
and every literal key used in the code must be defined.

Only English ships. No non-English translation is included, because an
unreviewed machine translation is worse than Redmine's own English fallback.
`rake redmine_sensei:locales LOCALE=<code> VERBOSE=1` lists what a translator
still has to cover.

## Upgrade

```sh
cd /path/to/redmine   # your Redmine home directory (or cd $REDMINE_HOME)
git -C plugins/redmine_sensei pull
RAILS_ENV=production bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei
```

Restart. New settings appear with their defaults without touching the stored
values.

## Uninstall

```sh
cd /path/to/redmine   # your Redmine home directory (or cd $REDMINE_HOME)
RAILS_ENV=production bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei VERSION=0
rm -rf plugins/redmine_sensei
```

Dropping the tables discards the audit trail. Export `sensei_proposals` and
`sensei_audit_entries` first if the record matters.

## Backup

The plugin adds fifteen tables to the Redmine database — proposals, runs, audit
entries, rules, skills, skill enablement, the retrieval index, embedding cache, chat
history, usage counters, MCP servers, MCP clients and access tokens, and project
budgets. A normal database backup is enough; there are no files to back up.

Two consequences worth knowing:

- Stored secrets are encrypted with a key derived from `secret_key_base`. A restore
  into an installation with a different `secret_key_base` cannot decrypt them: re-enter
  the keys, or move them to `REDMINE_SENSEI_*` environment variables, which are
  unaffected.
- With **Archive the prompt on every run** on, `sensei_runs.prompt_text` holds issue
  text verbatim, so that dump carries issue content as well as proposal content.
