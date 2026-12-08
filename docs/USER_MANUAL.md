# Redmine Sensei — User Manual

Version 1.6.0 · Redmine 6.0+ · MIT

This manual is for the people who use Sensei day to day: the administrator who
sets it up, the reviewer who decides what to apply, and the project manager who
reads the audit trail. It describes what each screen does and what every field
means. It does not explain the internals — for those, read
[ARCHITECTURE.md](ARCHITECTURE.md).

---

## Contents

1. [What Sensei does](#1-what-sensei-does)
2. [The three roles](#2-the-three-roles)
3. [How a change travels](#3-how-a-change-travels)
4. [Setting it up](#4-setting-it-up)
5. [Rules](#5-rules)
6. [The proposal screen](#6-the-proposal-screen)
7. [Approving, rejecting, reverting](#7-approving-rejecting-reverting)
8. [Bulk review](#8-bulk-review)
9. [The runs screen](#9-the-runs-screen)
10. [Scheduled analysis](#10-scheduled-analysis)
11. [Budgets](#11-budgets)
12. [Custom fields](#12-custom-fields)
13. [Dry run](#13-dry-run)
14. [The issue page block](#14-the-issue-page-block)
15. [Permissions](#15-permissions)
16. [Machine access: API and MCP](#16-machine-access-api-and-mcp)
17. [Command line](#17-command-line)
18. [Troubleshooting](#18-troubleshooting)
19. [Glossary](#19-glossary)
20. [The Ask panel](#20-the-ask-panel)
21. [Skills](#21-skills)
22. [Retrieval search](#22-retrieval-search)
23. [Inline completion](#23-inline-completion)
24. [Project health report](#24-project-health-report)

---

## 1. What Sensei does

Sensei asks a language model to propose a change to an issue, then treats that
proposal as untrusted input. A deterministic policy decides which of the
proposed fields are allowed and whether the values are valid, a person approves,
and the write is performed through Redmine's own permissions and workflow. The
values before and after are stored, so the change can be reverted.

The model never writes to an issue. `RedmineSensei::Applier` is the only code
that writes, and it writes as the person who approved.

## 2. The three roles

| Role | Needs | Can do |
| --- | --- | --- |
| Administrator | Redmine admin | Configure the provider, create rules, manage budgets, prune diagnostics, enable the MCP endpoint |
| Reviewer | `Review Sensei proposals` on the project | Approve, reject, revert, run an analysis on demand |
| Observer | `View Sensei proposals` on the project | Read proposals, the change table and the audit trail |

A user with neither permission does not see the plugin's project menu entry, the
issue page block, or the proposals at all. Redmine's project permission screen
is where these are granted, per role and per project.

## 3. How a change travels

```
issue saved → rule matches → model proposes → policy filters → proposal (pending)
    → reviewer approves → Issue#safe_attributes= as the reviewer → audit (before/after)
    → revert, if the issue has not changed since
```

Every step lands in a table:

| Table | Holds | Visible where |
| --- | --- | --- |
| `sensei_proposals` | One proposed change set per issue and rule | Proposals screen, issue page |
| `sensei_runs` | Every model call, refusal, skip and duplicate | Runs screen |
| `sensei_audit_entries` | Who did what, with before/after values | Proposal screen, audit trail |

## 4. Setting it up

### 4.1 Plugin settings

**Administration → Plugins → Redmine Sensei → Configure.**

| Setting | Default | What it does |
| --- | --- | --- |
| Enabled | off | Master switch. With it off, no analysis starts and no issue is proposed. |
| Mode | Default | `Default` = automation only; `AI-first` also opens the Ask panel and the retrieval search. See §4.2. |
| Endpoint | empty | Base URL of an OpenAI-compatible API, for example `https://api.example.com/v1`. |
| API key | empty | Sent as `Authorization: Bearer`. Leave empty to use the `REDMINE_SENSEI_API_KEY` environment variable instead, which keeps the key out of the database. |
| Protocol | auto | Wire format. `auto` reads the endpoint host: `api.anthropic.com` → native Claude, `generativelanguage.googleapis.com` → native Gemini, anything else → OpenAI-compatible. Pin it if a gateway hides the host. |
| Model | empty | Model name. Press **Detect models** to list what the provider reports. |
| Max output tokens | 1024 | Native Claude requires this; the others treat it as optional. |
| Fast model | empty | Optional. Used only for classification rules, where the answer is a tracker, category or priority id. Leave empty to use the main model everywhere. |
| Fallback model | empty | Optional. Tried once when the main model is throttled, refuses, or the connection fails. The run records which model answered. |
| Learn from past decisions | on | Put this rule's rejected and accepted proposals in the prompt, with the reason attached |
| Semantic context | off | Embedding lookup for similar issues and possible duplicates |
| Embedding model | empty | Required by semantic context, for example `text-embedding-3-small`. **Native Claude has no embeddings API**, so retrieval and semantic context are unavailable on that protocol. |
| Similarity threshold | 0.80 | Cosine similarity below which a neighbour is ignored |
| Similar issues shown | 5 | Neighbours pasted into the prompt and stored on the proposal |
| Examples per kind | 5 | How many rejected and how many accepted proposals are pasted in |
| Second-pass review | off | Asks the model a second time which of its own changes it still defends, and drops the rest before you see them. Costs one extra call per proposal. |
| Auto-apply confidence floor | 0 (off) | Percent. Auto-apply is refused when the model's lowest confidence for that proposal is below this number; the proposal then waits for a person. |
| Temperature | 0.2 | Lower is more literal. Sensei wants literal. |
| Request timeout | 60 | Seconds before a call is abandoned and recorded as failed. |
| Max pending proposals | 3 | Per issue. Above this, analysis is skipped rather than piling up review work. |
| Max prompt journals | 5 | How many recent journal entries are sent as context. |
| System instructions | empty | Extra instruction prepended to every prompt. Use it for house style, not for rules. |
| Dry run | off | Nothing is written anywhere, even on approval. See §13. |
| Daily call limit | 0 (unlimited) | Plugin-wide provider calls per day. |
| Daily token limit | 0 (unlimited) | Plugin-wide tokens per day. |
| MCP enabled | off | Turns on the JSON-RPC endpoint at `/sensei_mcp`. See §16. |
| Retention days | 90 | Diagnostics older than this are deleted by the prune task. |
| Max tool calls | 4 | How many tool round trips one analysis may make. 0 turns the tool loop off even when a rule names tools. |
| Tool timeout | 5 | Seconds a single tool may run before it is killed and the run records the timeout. |
| Per-user daily questions | 0 (unlimited) | Ask-panel questions per person per day, counted in the usage table on the runs screen. |

Two status lines tell you the truth about the configuration:

- A yellow banner on the **Rules** screen means Sensei is disabled or the
  provider is not configured. Nothing will run until both are green.
- The **Models cached** line shows how many models were detected and when. The
  list is cached for one hour.

### 4.2 Choosing a mode: Default or AI-first

Two controls, not one. **Enabled** is the on/off switch; **Mode** decides how far
the plugin reaches once it is on.

| | Default | AI-first |
| --- | --- | --- |
| Rules, proposals, review, revert | yes | yes |
| REST API and MCP | yes | yes |
| Skills screen and tool loop | yes | yes |
| The Ask panel in the project menu | no | yes |
| Retrieval search (`/projects/:id/sensei_search`) | no | yes |

Closing a surface in Default is an extra gate, never a way around a permission:
a person still needs the permission for the page they are opening. An unknown or
missing mode reads as Default, so an installation upgraded from a version without
modes never lands in an undefined state, and every change of mode is written to
the audit trail as `mode_changed` with the previous value, the new one and who
made the change.

Choose **Default** when you want governed automation only. Choose **AI-first**
when people should also be able to ask questions and search the project's
records. See §20, §21 and §22.

### 4.3 Enabling the module per project

**Project → Settings → Modules → Sensei.** Until the module is enabled, the
project menu entry, the issue page block and every rule scoped to that project
stay inactive. A rule with no project applies to every project that enabled the
module.

### 4.4 Model routing and the second pass

Two optional settings change how the model is asked, not what it may write.

**Fast model.** A classification rule — one whose fields are only tracker,
category and priority — is answered with a single id, so it does not need the
expensive model. Set **Fast model** and those rules use it; rules that write text
ignore it. The run still records which model answered.

**Fallback model.** When the main model is throttled (429), refuses, or the
connection fails, Sensei tries the fallback model once. A wrong endpoint or key is
never retried with a second model, because that would only fail twice. The run's
**Model** column shows which one answered.

**Second-pass review.** With it on, a second call shows the model its own proposed
changes and asks which it still defends; the rest are dropped before they reach
your queue. It fails open: if the second call errors or answers something
unparseable, the original proposal is kept, because the policy has already
validated it. It costs one extra request per proposal, so it is off by default.

### 4.5 Learning from past decisions

Every rejection you record carries a reason code, and every approval is the team
saying "yes, this is right". Sensei puts those decisions back into the prompt:

```
How a reviewer judged this rule before:
- REJECTED (hallucinated): {"priority_id":6}
- ACCEPTED: {"priority_id":5}
```

That is the cheapest quality improvement available: a rejection marked
*hallucinated* teaches the model what this project does not consider real, and an
acceptance teaches house style, without anyone editing the instruction. The
**Examples per kind** setting caps how many of each are pasted in; 0 turns the
block off while leaving the setting enabled. Turn **Learn from past decisions**
off entirely if you would rather the model saw nothing but the current issue.

Only the rule's own history is used, never another rule's, and only the field
values — never the issue text of the proposals it came from.

### 4.6 Semantic context and possible duplicates

Turn on **Semantic context** and set an **Embedding model** and Sensei will, for
each analysis, ask the provider to embed the issue and compare it with up to 500
other issues in the same project that the rule's author may see.

- Neighbours above the **Similarity threshold** appear on the proposal under
  **Possibly related issues**, with their score. Sensei does not create a
  Redmine duplicate relation — that is your decision, with its own audit trail.
- The same neighbours go into the prompt, which is what makes the model answer
  in the vocabulary of this project instead of generic English.

Vectors are cached per issue and refreshed when the issue changes, so an
untouched issue costs nothing after the first analysis. Nothing here needs a
database extension, and every failure — no model, no endpoint, a provider
without `/embeddings`, a network error — simply means the analysis runs without
semantic context.

A threshold of 0.80 is a reasonable start; raise it towards 0.90 if you see
unrelated issues being suggested.

### 4.7 Your first rule, end to end

1. **Administration → Plugins → Redmine Sensei → Configure**: set endpoint, key,
   model; tick **Enabled**; save.
2. **Administration → Redmine Sensei** (the Rules screen): **New rule**.
3. Name it `Triage`, leave the project empty, trigger `Issue updated`.
4. Tick **Priority** and **Assignee** as the fields it may change.
5. Instruction: *"If the issue is a blocker with no assignee, set the priority to
   Urgent and assign it to the project manager. Otherwise propose nothing."*
6. Leave **Auto apply** off. Save.
7. Enable the **Sensei** module on a project and edit one of its issues.
8. Open the issue. The **Sensei proposals** block appears at the bottom with the
   proposal, the current and proposed value of each field, and Approve / Reject.

## 5. Rules

A rule is the instruction plus the boundary: which event triggers it, which
fields the model may touch, and what it may spend.

| Field | Meaning |
| --- | --- |
| Name | Shown in proposals, runs and the audit trail. |
| Project | Empty means every project with the module enabled. |
| Trigger event | `Issue created` — on the first save. `Issue updated` — when one of the six addressable fields changes (subject, description, priority, assignee, tracker, status); a comment alone does not trigger. `Issue scheduled` — never by a save; picked up by the sweep (§10). |
| Kind | What the rule produces: a field edit, a note, a report or a classification. |
| Skill | Optional. A bound skill supplies the instruction and its tools; this rule still decides which fields may change and what it writes to (§21). |
| Target | *The issue* (default) or *Its project*. A project rule proposes the project's name, description and project custom fields, always with review. |
| Fields the AI may change | The whitelist. Anything the model returns outside it is dropped and recorded, never written. |
| Custom fields | Any issue custom field, offered as `cf_<id>`. See §12. |
| Stale days | `Issue scheduled` only: how long an issue must have been untouched to be swept. |
| Cooldown days | `Issue scheduled` only: skip an issue that already has a proposal from this rule inside this window. |
| Instruction | What the model is asked to do. Short, imperative, unambiguous. |
| Enabled | A disabled rule is skipped; its history stays. |
| Auto apply | Apply without review, but only when every accepted change is inside the auto-applyable subset (description, priority, assignee). Anything else waits for a person. |
| Daily call limit | Per rule. 0 defers to the plugin-wide limit. |
| Daily token limit | Per rule. 0 defers to the plugin-wide limit. |

A rule must allow at least one field; the form refuses to save otherwise.

### 5.1 Writing an instruction that works

- Name the condition and the action: *"If the subject has no project prefix, add
  it."*
- Say what to do when nothing applies: *"Otherwise propose nothing."* This stops
  the model inventing changes.
- Do not restate Redmine's rules. The policy and the workflow already enforce
  them, and a model cannot be trusted to.
- Keep it short. Long instructions drift.

### 5.2 Classification rules

A rule that only allows **Tracker**, **Category** and **Priority** is a
classification rule: the answer is one id per field, with nothing written. Point
**Fast model** at a cheap model and this becomes the lowest-cost automation in the
plugin — the one worth running on every new issue.

Category ids are validated against the issue's own project, so a category from
another project is refused rather than written.

## 6. The proposal screen

**Redmine Sensei → Proposals**, also reachable from the project menu.

| Column | Meaning |
| --- | --- |
| Checkbox | Selectable only for pending proposals you may review. |
| Issue | The target issue. |
| Rule | Which rule produced it. |
| Proposed changes | The field labels; the link opens the proposal. |
| Status | `pending`, `applied`, `rejected`, `reverted`, `stale`. |
| Confidence | The model's lowest confidence for that proposal. A dash means it reported none. The pending queue is ordered lowest first, so the most doubtful proposal is at the top. |
| Created | When the model proposed it. |

The status filter at the top right switches the list and re-queries on change.

Opening a proposal shows:

- **Overview** — issue, rule, model, creation time, the model's lowest confidence,
  and the rejection reason if there is one.
- **Rationale** — the model's explanation, in its own words.
- **Changes** — one row per field: the value now, the value proposed, and the
  model's confidence for that field as a percentage.
- **Decision** — approve with an optional note, reject with a reason, or revert
  when applied.
- **Audit log** — every action on this proposal, who did it, when, and the JSON
  detail behind it.

## 7. Approving, rejecting, reverting

### Approve

Writes the change as you, so Redmine enforces your permissions and the workflow
transitions. Before writing, Sensei re-reads the issue and compares it with the
recorded baseline:

- If someone else changed a field in the proposal since it was made, the apply
  is refused and the proposal becomes `stale`. Nothing is written.
- If Redmine would silently drop a field — read-only for you, workflow step not
  allowed — the apply fails and names the fields. Sensei never writes a partial
  change set on purpose.
- With **Dry run** on, approval is refused outright.

The journal entry Sensei adds carries your name and a note pointing at the
proposal.

### Reject

Stores who rejected it, the optional note, and one reason:

| Reason | Use it when |
| --- | --- |
| Wrong value | The field choice was right, the value was not. |
| Bad wording | Text is clumsy or unclear. |
| Hallucinated | The model invented something not in the issue. |
| Not needed | The change was unnecessary this time. |
| Other | Anything else — say why in the note. |

Only a pending proposal can be rejected. The reason feeds the **Rejection
summary** on the rules screen: a rising *hallucinated* count means the model or
the instruction is at fault, an even spread usually means the rule fires too
often.

### Revert

Available on an applied proposal. Restores the recorded before-values, and only
while the issue still matches what Sensei wrote — if someone edited the field
afterwards, revert is refused and nothing changes. Revert is allowed even with
dry run on, because it undoes a write that happened before the switch.

### What a proposal cannot do

| Attempt | Result |
| --- | --- |
| Write a field the rule did not allow | Field dropped, reason recorded in the run |
| Write an id that does not exist or is not assignable | Field refused, reason recorded |
| Write a field you cannot edit | Apply fails, nothing written |
| Write after someone else edited the issue | Proposal becomes `stale`, nothing written |
| Write twice | The second apply is refused; only a pending proposal applies |

## 8. Bulk review

Tick several pending proposals, choose **Approve and apply** or **Reject**, and
press **Apply to selected**. The counter next to the button shows how many are
selected; the button is disabled until at least one is. A reject applies the same
reason to every selected proposal, and the note must be written accordingly.

Bulk actions are all-or-nothing per proposal, not per batch: the response names
what succeeded and what failed, with the reason for each failure.

## 9. The runs screen

**Redmine Sensei → Runs.** Every model call, refusal, skip and duplicate lands
here with the reason. It is the first place to look when "nothing happened".

| Status | Meaning |
| --- | --- |
| `succeeded` | The provider answered and the policy produced at least one proposal. |
| `skipped` | No call was made, or nothing survived the policy. Always carries the reason. |
| `failed` | The call was made and failed. The error message is the provider's. |
| `running` | In flight. A run stuck here means the worker died mid-call. |

The **Decisions** column shows, per field, whether it was `dropped` (not on the
rule's whitelist) or `refused` (whitelisted but invalid), with the reason.

Common `skipped` reasons and what they mean:

| Message | Cause | Fix |
| --- | --- | --- |
| `pending proposal limit reached for this issue` | Too many unreviewed proposals | Review the queue, or raise *Max pending proposals* |
| `duplicate of proposal #N` | The same change is already pending | Review the existing proposal |
| Budget message | A daily call or token limit is spent | Raise the budget or wait for the next day |
| Policy dropped everything | The model returned nothing usable | Tighten the instruction to the allowed fields |

## 10. Scheduled analysis

An `Issue scheduled` rule is never triggered by a save. It is picked up by the
sweep, which you run one of three ways:

- The **Run sweep** button on the rules screen.
- `rake redmine_sensei:triage` (cron entry point).
- Any external scheduler calling that task.

The sweep selects issues that are open, visible to the rule's author, untouched
for `stale_days`, in the rule's project or in projects that enabled the module,
and without a proposal from the same rule inside `cooldown_days`. It stops at the
plugin's batch limit, 50 by default.

A typical cron entry:

```cron
30 2 * * * cd /var/www/redmine && RAILS_ENV=production bin/bundle exec rake redmine_sensei:triage
```

There is no in-process timer. If the cron entry is missing, nothing is swept —
that is a monitoring concern, not a silent failure: the rules screen shows the
last run per rule.

## 11. Budgets

Two limits, at two levels, counted from the run table:

| Level | Where | Counts |
| --- | --- | --- |
| Plugin | Settings → Daily call / token limit | Every rule, every project |
| Rule | Rule form → Daily call / token limit | That rule |

A rule limit of 0 defers to the plugin limit; a plugin limit of 0 means
unlimited. Only runs that actually called the provider are counted — `skipped`
runs are not, so a spent budget cannot be eaten by skips.

When a limit is reached the analysis is recorded as `skipped` with the reason and
no call is made. Nothing is queued to retry: the next trigger after the counter
resets is the next chance.

## 12. Custom fields

Any issue custom field can be addressed by a rule. It appears in the rule form
under **Custom fields** and is stored as `cf_<id>`, matching Redmine's own
parameter naming.

Sensei validates a custom field value with the format's own validator — the same
check Redmine runs on save — and only offers list and enumeration choices that
exist. Multi-value fields are compared as sorted lists, so reordering does not
produce a phantom change.

Project, user and time-entry custom fields are out of scope; only issue custom
fields are addressable.

## 13. Dry run

**Settings → Dry run.** With it on:

- Analysis still runs and proposals are still created, so you can see what the
  model would do and how the policy judges it.
- Approve is refused, `auto_apply` is refused, and no issue is ever written.
- Revert remains available, because it only undoes a write from before the
  switch.

Use it to evaluate a new instruction on real issues without risk. Turn it off
when you trust the rule.

## 14. The issue page block

At the bottom of an issue, the **Sensei proposals** block lists up to five pending
proposals for that issue with the change table and, for reviewers, Approve and
Reject buttons. Users with `Run Sensei analysis` also get **Analyze now**, which
runs every enabled rule of the project against this issue immediately and returns
the proposals it created.

The block is read-only for observers and invisible to users without the view
permission.

## 15. Permissions

Granted per role, per project, at **Administration → Roles and permissions**.

| Permission | Grants | Scope |
| --- | --- | --- |
| View Sensei proposals | Read proposals, changes and audit trail | Project module |
| Review Sensei proposals | Approve, reject, revert | Project module |
| Run Sensei analysis | Analyze now on an issue | Project module |
| Use Sensei chat | The Ask panel, its live answer stream, and inline completion of the issue description | Project module |
| View Sensei reports | The project health report | Project module |
| Plugin administration | Settings, rules, budgets, prune, MCP switch | Redmine admin only |

Two rules worth knowing:

- Approving does not bypass Redmine. If your role cannot edit that field, or the
  workflow forbids the transition, the apply fails and says so.
- `auto_apply` acts as the rule's author, so the author's permissions are the ones
  Redmine checks.

## 16. Machine access: API and MCP

### REST

| Endpoint | Method | Who |
| --- | --- | --- |
| `/sensei_proposals.json` | GET | View permission |
| `/sensei_proposals/:id.json` | GET | View permission |
| `/sensei_proposals/:id/approve.json` | POST | Review permission |
| `/sensei_proposals/:id/reject.json` | POST | Review permission |
| `/sensei_proposals/:id/revert.json` | POST | Review permission |
| `/sensei_proposals/bulk.json` | POST | Review permission |
| `/sensei_models.json` | GET | Administrator |
| `/projects/:id/sensei/analyze/:issue_id.json` | POST | Run analysis |
| `/projects/:id/sensei_search.json` | GET | View permission, AI-first only |
| `/projects/:id/sensei_chat.json` | GET, POST | Use chat permission, AI-first only |

JSON requests authenticate with a Redmine API key and require **REST API** to be
enabled in Redmine's settings. The payload includes `rejection_reason`, `null`
until a proposal is rejected. Full request and response shapes:
[API.md](API.md).

### MCP

When **MCP enabled** is on, `POST /sensei_mcp` speaks JSON-RPC 2.0 with four
tools: `list_proposals`, `get_proposal`, `approve_proposal`, `reject_proposal`.
It uses Redmine API keys and the same project permissions as the UI. Anonymous
callers get a JSON error, not a login page. Turn it off when no MCP client needs
it.

## 17. Command line

| Task | Use |
| --- | --- |
| `rake redmine_sensei:stats` | Proposal and run counts. First check when something looks wrong. |
| `rake redmine_sensei:models` | List the models the configured provider reports. |
| `rake redmine_sensei:triage` | Queue the scheduled sweep. The cron entry point. |
| `rake redmine_sensei:prune` | Delete diagnostics and never-applied proposals older than the retention setting. |
| `rake redmine_sensei:locales LOCALE=de VERBOSE=1` | Report which translation keys a locale still misses. |
| `rake redmine_sensei:evaluate` | Replay recorded model answers through the real pipeline and report per-case pass/fail. Runs in CI. |
| `rake redmine_sensei:index PROJECT=identifier` | Build the retrieval index for one project, or every active project. Costs one embedding call per record. |
| `rake redmine_sensei:search Q="text" PROJECT=identifier` | Query the index from the console, with the same visibility filter as the screen. |

Prune is destructive for diagnostics only: it deletes runs and proposals that
were never applied. Applied proposals and their audit entries are kept, because
they are the record of what happened to an issue.

## 18. Troubleshooting

| Symptom | Check | Fix |
| --- | --- | --- |
| Nothing happens when I save an issue | Yellow banner on the rules screen; module enabled; rule enabled; trigger matches | Enable Sensei and configure the endpoint/model |
| A run says `skipped` | The message column | It names the cause: pending limit, duplicate, budget, or policy |
| A run says `failed` | The error column | Provider unreachable, wrong key, wrong model name, or timeout |
| Proposal has fewer fields than expected | The **Decisions** column on the run | Fields not on the whitelist are dropped by design; widen the rule |
| Apply refuses | Message under the proposal | Issue changed (stale), you cannot edit the field, workflow forbids it, or dry run is on |
| Model list empty | Endpoint, key, and whether the provider implements `/models` | Some providers do not; type the model name |
| Sweep proposes nothing | `stale_days` and `cooldown_days`, and the last run per rule | A cooldown suppresses issues that were already proposed |
| Screens look unstyled | Plugin assets not being served | See Installation in [README](../README.md) |

Logs: Rails production log, lines prefixed with the plugin name. The runs screen
usually answers faster than the log.

## 19. Glossary

| Term | Meaning |
| --- | --- |
| Proposal | A set of field changes the model suggested for one issue, pending a decision |
| Baseline | The field values recorded when the proposal was created; used for the diff and for stale detection |
| Policy | The deterministic filter between the model and the database: whitelist, value validation, no-op removal |
| Stale | A proposal whose issue changed after the proposal was made, so applying it would discard someone's work |
| Whitelist | The fields a rule allows the model to change |
| Sweep | The scheduled pass that finds stale issues for `Issue scheduled` rules |
| Run | One attempt to get a proposal: the model call plus the policy's verdict |
| Audit entry | An immutable record of an action on a proposal, with actor and detail |
| Auto apply | Applying without review, limited to description, priority and assignee |
| Dry run | Analysis without any write, for evaluation |
| Mode | Default (automation only) or AI-first (also the Ask panel and retrieval search) |
| Skill | A named capability: an instruction, the read-only tools it may use, and examples |
| Tool | One read-only function the model may ask for during an analysis, e.g. `search_issues` |
| Index entry | One embedded record (issue, comment or wiki page) used by search and the Ask panel |

## 20. The Ask panel

**Project menu → Ask about this project.** Available in AI-first mode to anyone
holding **Use Sensei chat** on that project. One conversation per person per
project; reopening the page shows the earlier questions and answers.

What the panel does:

- turns your question into a retrieval query, keeps the records **you** may read,
  and pastes their titles and snippets into the prompt;
- answers with citations, each one a record that exists and that you can open;
- stores the question and the answer in the conversation;
- shows the answer **as it is written**, instead of after the whole reply. Without
  JavaScript, or on a browser without stream support, the panel falls back to the
  ordinary submit and the answer appears on the next page.

What it never does:

- it does not write to an issue. If the model suggests a change, the change
  becomes a normal **pending proposal** — same whitelist, same policy, same
  reviewer — and the answer links to it;
- it does not answer from records you cannot read, and a citation you are not
  allowed to see is never listed;
- it does not invent an issue to attach a proposal to: a proposal is only created
  when an enabled rule of the project exists and at least one field survives the
  policy.

If answers stop, check in this order: the plugin is enabled and in AI-first mode;
the provider is configured; the **Per-user daily questions** limit has not been
reached.

## 21. Skills

**Administration → Sensei skills.** A skill names a capability: an instruction,
the read-only tools it may use, and a few examples. Two sources appear on the
same page:

- **From plugins** — registered by code, listed read-only. Editing them here
  would be a lie that a reload would erase.
- **From the database** — created and edited by an administrator. A database
  skill cannot use the key of a code skill.

From the list you can:

| Action | What it does |
| --- | --- |
| **Projects** (the number in that column) | Choose which projects may use this skill. No tick means the skill is unusable there, including test invoke. |
| **Run** (test invoke) | Run the skill once against an issue and a rule. It shows what the model proposed, what the policy accepted, dropped and refused — and stores nothing. |
| **Edit**, **Delete** | Database skills only |

A new skill starts enabled in **no** project. Tick the projects that should have
it; the selection is saved as a whole, so unticking removes it.

**Tools.** Every tool is read-only and reads through the same visibility as the
person running the analysis: `search_issues`, `read_issue`, `list_versions`,
`assignable_users`, `read_wiki_page`, `find_related`. A rule names the tools its
analysis may use; `Max tool calls` and `Tool timeout` cap the loop.

Full reference, including how to register a skill from another plugin:
[SKILLS.md](SKILLS.md).

## 22. Retrieval search

**Project menu → Ask about this project → Search**, or
`/projects/:project_id/sensei_search`. AI-first mode only; needs **View Sensei
proposals**.

The index is built explicitly — nothing embeds your issues in the background:

```sh
RAILS_ENV=production bin/rails redmine_sensei:index PROJECT=my-project
```

Until it runs, search returns nothing rather than an error. Results are issues,
comments and wiki pages, ordered by cosine similarity, and every result is
filtered by what you may see **before** the comparison happens, so a private
issue cannot surface — not even as a score.

Re-run `redmine_sensei:index` after a bulk import. It costs one embedding call
per record, which is why it is a command and not a callback.

## 23. Inline completion

While you type an issue description in AI-first mode, Sensei may offer a
continuation after a short pause. It appears under the field; press **Tab** to
accept it, or keep typing to ignore it.

- It needs **Use Sensei chat** on the project, and the plugin must be in AI-first
  mode. Otherwise nothing is offered and nothing is sent.
- Tab is only intercepted while a suggestion is on screen; Shift+Tab, Ctrl+Tab and
  Alt+Tab always move focus normally.
- It counts against the same per-user daily limit as a question, so a long
  afternoon of editing can exhaust the limit.
- This is the only feature that sends text you have not saved yet. If that matters
  for a project, leave it in Default mode or do not grant **Use Sensei chat**.
- The wiki editor is covered too: it is the same endpoint and the same gating, and
  Tab behaves identically.

## 24. Project health report

**Project health** in the project menu. It shows, for a window of days you choose:

| Figure | Meaning |
| --- | --- |
| Open issues | Issues whose status is open, by your installation's own definition |
| Overdue | Open issues whose due date has passed |
| Stale | Open issues with no change in 14 days |
| Hours logged | Time entries on the project inside the window |
| Comments | Non-empty journal notes on the project's issues inside the window |

The summary above the table can be written by the model. If no provider is
configured, or your daily limit is reached, the page still shows a plain sentence
built from the same numbers — the figures are never written by the model.

It needs **View Sensei reports** on the project and AI-first mode.
