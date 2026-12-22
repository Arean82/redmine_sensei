# Redmine Sensei — User Manual

**Enterprise edition · Version 1.6.2 · Redmine 6.0 or later · MIT licence**

---

## Document control

| | |
| --- | --- |
| **Document** | Redmine Sensei — User Manual |
| **Applies to** | Redmine Sensei 1.6.2 (`RedmineSensei::VERSION`) |
| **Platform** | Redmine 6.0 or later; verified on Redmine 7.0.3 / Rails 8.1.4 |
| **Audience** | Redmine administrators, reviewers, project managers, integration developers |
| **Classification** | Public — ships with the plugin |
| **Owner** | Arean Narrayan |
| **Source of truth** | This file, `docs/USER_MANUAL.md`, in the plugin repository |
| **Review trigger** | Every release that changes a screen, a setting, a permission or a task |

### How this manual is organised

Six parts, in the order you meet them:

| Part | Covers | Read it when |
| --- | --- | --- |
| **I — Orientation** | What Sensei is, who does what, how a change travels | Before evaluating the plugin |
| **II — Install and configure** | Requirements, installation, upgrade, first run, providers, every setting, modes | During rollout |
| **III — Automation** | Rules, proposals, review, auto-apply, scheduling, budgets | Day-to-day automation work |
| **IV — Knowledge and the assistant** | Skills, retrieval, embeddings, the Ask panel, completion, reports | Turning on AI-first features |
| **V — Integrations** | REST API, MCP endpoint, MCP client, command line | Wiring Sensei to other systems |
| **VI — Assurance and operations** | Permissions, security, data handling, runbook, troubleshooting, FAQ | Running it in production |

### Conventions

| Convention | Meaning |
| --- | --- |
| **Bold** | A control you click, a screen name, or a value you type |
| `monospace` | A setting key, status value, column name, task or URL |
| **Administration → …** | A path through Redmine's own menu |
| ⚠ | Something that can destroy or expose data if done carelessly |
| *Default* column | The value a fresh installation has, from `RedmineSensei::DEFAULT_SETTINGS` |

### Related documents

| Document | Purpose |
| --- | --- |
| [README](../README.md) | Feature matrix, quick start, screenshots |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Components, request flow, data model, determinism boundary |
| [SECURITY.md](SECURITY.md) | Trust boundaries, credentials, outbound data, threat notes |
| [OPERATIONS.md](OPERATIONS.md) | Install detail, queue, monitoring, backup, upgrade |
| [API.md](API.md) | Every REST and MCP payload, field by field |
| [SKILLS.md](SKILLS.md) | Skill registry, tools, registering skills from code |
| [PROTOCOLS.md](PROTOCOLS.md) | Wire formats, credentials per provider, registering a protocol |
| [CHANGELOG.md](../CHANGELOG.md) | Release-by-release changes |

---

## Contents

**Part I — Orientation**

1. [What Sensei does](#1-what-sensei-does)
2. [Roles and responsibilities](#2-roles-and-responsibilities)
3. [The lifecycle of a change](#3-the-lifecycle-of-a-change)

**Part II — Install and configure**

4. [Requirements and compatibility](#4-requirements-and-compatibility)
5. [Installation](#5-installation)
6. [Upgrading, rolling back and uninstalling](#6-upgrading-rolling-back-and-uninstalling)
7. [First-run setup](#7-first-run-setup)
8. [Providers and protocols](#8-providers-and-protocols)
9. [Settings reference](#9-settings-reference)
10. [Modes: Default and AI-first](#10-modes-default-and-ai-first)
11. [Model routing and second-pass review](#11-model-routing-and-second-pass-review)

**Part III — Automation**

12. [Rules](#12-rules)
13. [Writing an instruction that works](#13-writing-an-instruction-that-works)
14. [Classification rules](#14-classification-rules)
15. [Custom fields](#15-custom-fields)
16. [The proposal screen](#16-the-proposal-screen)
17. [Approving, rejecting and reverting](#17-approving-rejecting-and-reverting)
18. [Bulk review](#18-bulk-review)
19. [Auto-apply and the confidence floor](#19-auto-apply-and-the-confidence-floor)
20. [Dry run](#20-dry-run)
21. [Scheduled analysis](#21-scheduled-analysis)
22. [Budgets and quotas](#22-budgets-and-quotas)
23. [Learning from past decisions](#23-learning-from-past-decisions)
24. [Multi-agent analysis](#24-multi-agent-analysis)
25. [The issue page block](#25-the-issue-page-block)

**Part IV — Knowledge and the assistant**

26. [Skills and tools](#26-skills-and-tools)
27. [The retrieval index](#27-the-retrieval-index)
28. [Embeddings and vector stores](#28-embeddings-and-vector-stores)
29. [Semantic context and possible duplicates](#29-semantic-context-and-possible-duplicates)
30. [The Ask panel](#30-the-ask-panel)
31. [Inline completion](#31-inline-completion)
32. [Project health report](#32-project-health-report)

**Part V — Integrations**

33. [REST API](#33-rest-api)
34. [MCP endpoint: Sensei as a server](#34-mcp-endpoint-sensei-as-a-server)
35. [MCP servers: Sensei as a client](#35-mcp-servers-sensei-as-a-client)
36. [Command line](#36-command-line)

**Part VI — Assurance and operations**

37. [Permissions and access control](#37-permissions-and-access-control)
38. [Security and data handling](#38-security-and-data-handling)
39. [Operations runbook](#39-operations-runbook)
40. [Troubleshooting](#40-troubleshooting)
41. [FAQ](#41-faq)
42. [Known limitations](#42-known-limitations)
43. [Support, versioning and releases](#43-support-versioning-and-releases)

**Appendices**

- [A. Glossary](#appendix-a-glossary)
- [B. Demo data for screenshots](#appendix-b-demo-data-for-screenshots)
- [C. Revision history of this manual](#appendix-c-revision-history-of-this-manual)

---

# Part I — Orientation

## 1. What Sensei does

Sensei asks a language model to propose a change to an issue, then treats that
proposal as untrusted input. A deterministic policy decides which of the
proposed fields are allowed and whether the values are valid, a person approves,
and the write is performed through Redmine's own permissions and workflow. The
values before and after are stored, so the change can be reverted.

The model never writes to an issue. `RedmineSensei::Applier` is the only code
that writes, and it writes as the person who approved.

### 1.1 The three guarantees

| Guarantee | Enforced by | Break-glass? |
| --- | --- | --- |
| The model cannot write anything | No write path exists outside `Applier`, which only runs on approval | No |
| A change cannot exceed the rule | Policy whitelist, per-field validation, drop/refuse recording | No — widen the rule instead |
| Every change is reversible and attributable | Baseline values stored, audit entries per action, revert guarded by "issue unchanged since" | No |

### 1.2 What Sensei is not

- Not a chatbot bolted onto Redmine: the Ask panel is a separate, optional
  surface, and its suggestions follow the same proposal path as a rule.
- Not a workflow engine: it proposes; Redmine's workflow, roles and permissions
  still decide whether a write is legal.
- Not a data-export tool: what leaves your instance is bounded and listed in
  [§38.3](#383-what-leaves-your-instance).

### 1.3 Feature map

| Capability | Surface | Mode |
| --- | --- | --- |
| Governed field automation | Rules → proposals → review | Both |
| Bulk review | Proposals screen | Both |
| Scheduled sweep of stale issues | `redmine_sensei:triage` + cron | Both |
| Budget and quota control | Settings and rule form | Both |
| Read-only tools during analysis | Skills, `Max tool calls` | Both |
| External data via MCP | Settings and MCP servers page | Both |
| REST API and MCP endpoint | `/sensei_proposals`, `/sensei_mcp` | Both |
| Project Q&A with citations | Ask panel | AI-first |
| Retrieval search | `/projects/:id/sensei_search` | AI-first |
| Inline description completion | Issue and wiki editors | AI-first |
| Project health narrative | `Project health` page | AI-first |

---

## 2. Roles and responsibilities

| Role | Needs | Can do | Cannot do |
| --- | --- | --- | --- |
| **Administrator** | Redmine administrator | Configure the provider, create rules and skills, set budgets, prune diagnostics, enable MCP, manage MCP servers, change mode | Approve a proposal in a project they are not a reviewer of |
| **Reviewer** | `Review Sensei proposals` on the project | Approve, reject, revert, run an analysis on demand | Change settings, rules or budgets |
| **Observer** | `View Sensei proposals` on the project | Read proposals, the change table, the audit trail | Approve, reject, revert, run an analysis |
| **Assistant user** | `Use Sensei chat` on the project | Ask panel, inline completion | Anything a reviewer can do, unless also granted |
| **Report reader** | `View Sensei reports` on the project | Project health page | Proposals, unless also granted |
| **Integration** | Redmine API key with the same project permissions | REST endpoints, MCP tools | Anything outside its user's permissions |

A user with none of these permissions does not see the plugin's project menu
entry, the issue page block, or any proposal. Redmine's project permission screen
is where they are granted, per role and per project — see
[§37](#37-permissions-and-access-control).

### 2.1 Recommended split for a first rollout

| Activity | Owner |
| --- | --- |
| Provider choice, key custody, budget sizing | Platform / IT |
| Rule authoring and instruction wording | Project lead + reviewer |
| Daily approval queue | Named reviewer per project |
| Weekly look at the runs screen and rejection summary | Project manager |
| Prune, retention, index rebuild | Operations |

---

## 3. The lifecycle of a change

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

### 3.1 The stages in detail

| Stage | What happens | Recorded as |
| --- | --- | --- |
| 1. Trigger | An issue is created or updated, or the sweep selects a stale issue | A run with status `running` |
| 2. Gate check | Plugin enabled, module enabled, rule enabled, trigger matches, budgets not spent, pending limit not reached | `skipped` with the reason, or the call proceeds |
| 3. Prompt build | Instruction, issue context, visible comments, references, optional neighbours and past decisions | Nothing separate — the run holds the model and token counts |
| 4. Model answer | Provider called once, retried once on 429/5xx only | `succeeded` or `failed` with the provider's message |
| 5. Policy | Whitelist, value validation, no-op removal, duplicate detection | Per-field `dropped` or `refused` with reasons |
| 6. Proposal | Surviving changes stored with baseline values | A `pending` proposal, or `skipped` if nothing survived |
| 7. Review | A reviewer approves or rejects with a reason | Audit entry, `applied` or `rejected` |
| 8. Apply | `Issue#safe_attributes=` as the reviewer, journal notes the proposal | Audit entry with before/after |
| 9. Revert | Before-values restored, only while the issue still matches | Audit entry |

### 3.2 Where to look when something did not happen

| Question | Answer lives in |
| --- | --- |
| Did Sensei even try? | Runs screen, newest first |
| Why was it skipped? | The `Message` column of the `skipped` run |
| Why did the model's field vanish? | The `Decisions` column of the run |
| Who approved this? | Proposal → **Audit log** |
| What did the field look like before? | Proposal → **Changes** (current vs proposed) and the audit detail |

### 3.3 The runs screen in detail

**Redmine Sensei → Runs.** Every model call, refusal, skip and duplicate lands here
with the reason. It is the first place to look when "nothing happened".

![The runs screen](images/runs.png)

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

The runs screen also carries the usage table that the per-user daily question limit
is counted from, and the token counts per run. A `running` row older than your queue
timeout is evidence of a dead worker, not of a slow model.

---

# Part II — Install and configure

## 4. Requirements and compatibility

| Component | Supported |
| --- | --- |
| Redmine | 6.0 or later (declared); verified on **7.0.3**, CI also targets **6.1-stable** |
| Rails | As shipped with your Redmine (verified on 8.1.4) |
| Ruby | As required by your Redmine — 6.1 allows `< 3.5`, 7.0 allows `< 4.1`. Verified on **3.3.8, 3.4.8 and 4.0.1** |
| Database | Any Redmine-supported database; only ANSI SQL is used (`COALESCE`, bind parameters) |
| Queue | ActiveJob with a running worker (Redmine's default production setup) |
| Provider | Six built-in wire formats plus any registered protocol — see [§8](#8-providers-and-protocols) |
| Gems | **None added** to the host bundle |
| Locales | English shipped; the UI is fully translatable |

Migrations are `ActiveRecord::Migration[6.1]` with `change`, so they roll back
cleanly. They are owned by Redmine's own task and recorded under the
`<version>-redmine_sensei` key; running `db:migrate` instead does not register
them.

### 4.1 Disk, memory and network

| Resource | Expectation |
| --- | --- |
| Disk | Three tables plus the index table. Proposals and runs grow with usage; prune bounds them (`retention_days`, default 90) |
| Memory | Nothing resident. Analysis runs inside a normal worker process |
| Outbound network | HTTPS to the provider endpoint; HTTPS or a local process for an MCP server; HTTPS to Qdrant if you use it |
| Inbound network | None, unless you enable the MCP endpoint or the REST API for external clients |

---

## 5. Installation

### 5.1 Install

From the Redmine root:

```sh
cd /path/to/redmine   # your Redmine home directory (or cd $REDMINE_HOME)

git clone https://github.com/Arean82/redmine_sensei.git plugins/redmine_sensei

# One migration run per environment you actually use.
RAILS_ENV=production  bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei
RAILS_ENV=development bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei
```

Without git, download the archive from
[Releases](https://github.com/Arean82/redmine_sensei/releases), unpack it as
`plugins/redmine_sensei`, then run the two migrate commands above.

Restart the application **and the job worker** afterwards. The plugin is
disabled until an administrator configures it.

### 5.2 Modes of operation after install

| State | Effect |
| --- | --- |
| Installed, **Enabled** off | Nothing runs. Screens exist; the rules screen shows a banner explaining why |
| Enabled, provider unset | Nothing runs; the banner names the missing provider fields |
| Enabled, provider set, no rules | Nothing runs until a rule exists |
| Enabled, provider set, rule enabled, module on | Automation is live |

### 5.3 Verify

```sh
RAILS_ENV=production bin/rails runner \
  'puts RedmineSensei::VERSION; puts (SenseiRule.column_names & %w[daily_call_limit daily_token_limit stale_days cooldown_days]).inspect'
```

Expected for this release:

```
1.6.2
["daily_call_limit", "daily_token_limit", "stale_days", "cooldown_days"]
```

Then confirm in the UI:

1. **Administration → Plugins** lists *Redmine Sensei* with version 1.6.2.
2. **Administration → Redmine Sensei** (the rules screen) opens.
3. **Administration → Sensei skills** lists the built-in skills.
4. A project with the **Sensei** module enabled shows **Sensei proposals** in its
   menu.

### 5.4 Development-environment caveat

Redmine's `config/environments/development.rb` requires the `listen` gem, which
sits in the `development` group. If your bundle excludes that group — Redmine
ships `.bundle/config` with `BUNDLE_WITHOUT: "development:test"` — the
development migrate aborts with `Gem::LoadError: listen is not part of the bundle`.
Fix it once:

```sh
bin/bundle config set --local without test
bin/bundle install
RAILS_ENV=development bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei
```

Restore the shipped setting afterwards with
`bin/bundle config set --local without development:test`. Production is
unaffected either way — it does not load `listen`.

---

## 6. Upgrading, rolling back and uninstalling

### 6.1 Upgrade

```sh
cd /path/to/redmine   # your Redmine home directory (or cd $REDMINE_HOME)
# replace plugins/redmine_sensei with the new release (git pull, or unpack the archive)
RAILS_ENV=production bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei
RAILS_ENV=production bin/bundle exec rake assets:precompile   # only when the release changes assets
```

Restart the application **and the worker**. Then check, in order:

1. **Administration → Plugins** shows the new version.
2. The rules screen opens without a banner you did not expect.
3. Runs screen shows new activity after the next issue edit.

New settings are merged from `DEFAULT_SETTINGS` on read, so a setting added by a
newer release is never `nil` on an existing installation — but its default is in
force, not your old behaviour. Read the `CHANGELOG.md` section for the release you
install before assuming nothing changed.

### 6.2 Roll back a release

1. Stop the worker and the application.
2. Restore the previous `plugins/redmine_sensei` tree.
3. Run `RAILS_ENV=production bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei VERSION=<previous>` **only** if the newer release added a
   migration you must undo; otherwise leave the schema alone (old code ignores the
   added tables).
4. Start the application, then the worker.

⚠ Migrations that only *add* tables and columns are safe to leave in place. A
release that renamed or dropped a column is called out as a major bump in the
changelog — follow that section literally.

### 6.3 Uninstall

1. Turn **Enabled** off and let the pending queue drain or be rejected.
2. Export what you need to keep: proposals, runs and audit entries are ordinary
   tables — `sensei_proposals`, `sensei_runs`, `sensei_audit_entries`, plus
   `sensei_rules`, `sensei_skills`, `sensei_index_entries`, `sensei_mcp_servers`,
   `sensei_chats`, `sensei_chat_messages`, `sensei_usages`, `sensei_embeddings`,
   `sensei_skill_projects`, `sensei_mcp_clients`, `sensei_mcp_access_tokens`.
3. Remove the plugin directory.
4. Run `RAILS_ENV=production bin/bundle exec rake redmine:plugins:migrate NAME=redmine_sensei VERSION=0` to drop the tables, or keep them and drop them later.
5. Delete the settings row if you want the API key gone with it:
   `Setting.find_by(name: 'plugin_redmine_sensei')&.destroy` — the key is
   encrypted at rest, but a settings dump still contains the ciphertext.
6. Restart the application and the worker.

⚠ Uninstalling drops the audit trail with the tables. That trail is your record of
which automated change touched which issue. Export first if it matters.

---

## 7. First-run setup

### 7.1 Checklist

| # | Step | Where | Done when |
| --- | --- | --- | --- |
| 1 | Choose the provider and protocol | Outside Redmine | You have an endpoint URL, a key, and a model name |
| 2 | Enter endpoint, key, model; tick **Enabled** | Administration → Plugins → Redmine Sensei → Configure | The status banner on the rules screen is gone |
| 3 | Detect or type the model name | Same screen → **Detect models** | The model field holds a name the provider accepts |
| 4 | Decide the mode | Same screen → **Mode** | *Default* unless you want the Ask panel and search |
| 5 | Create one rule per job | Rules screen → **New rule** | The rule is enabled and shows a trigger |
| 6 | Enable the Sensei module per project | Project → Settings → Modules | The project menu shows **Sensei proposals** |
| 7 | Grant permissions per role | Administration → Roles and permissions | A reviewer role has *Review Sensei proposals* |
| 8 | Run one analysis by hand | Issue → **Analyze now** | A pending proposal appears |
| 9 | Review it | Proposal screen | Approve or reject with a reason |
| 10 | Check the run | Runs screen | Status `succeeded`, decisions as expected |
| 11 | Schedule the sweep, if used | cron | `redmine_sensei:triage` runs nightly |
| 12 | Schedule prune | cron | `redmine_sensei:prune` runs nightly |

### 7.2 Your first rule, end to end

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

### 7.3 The two status lines that tell you the truth

- A yellow banner on the **Rules** screen means Sensei is disabled or the
  provider is not configured. Nothing will run until both are green.
- The **Models cached** line shows how many models were detected and when. The
  list is cached for one hour.

### 7.4 Enabling the module per project

**Project → Settings → Modules → Sensei.** Until the module is enabled, the project
menu entry, the issue page block and every rule scoped to that project stay
inactive. A rule with no project applies to every project that enabled the module.

| Rule's project | Module on in project A | Module off in project B |
| --- | --- | --- |
| Empty (global) | Runs in A | Never runs in B |
| Project A | Runs in A | — |
| Project B | — | Never runs in B |

The module is also what makes the project appear in a skill's **Projects** selection
and in retrieval search.

---

## 8. Providers and protocols

Sensei speaks six wire formats natively. The format is the **protocol**; the
vendor is whatever you point it at.

| Protocol | Typical endpoint | Model list | Tools | Embeddings |
| --- | --- | --- | --- | --- |
| **OpenAI-compatible** | `https://api.example.com/v1` | `/models` when implemented | Yes | Yes |
| **Anthropic** | `https://api.anthropic.com/v1` | `/models` | Yes | **No** — native Claude has no embeddings API |
| **Gemini** | `https://generativelanguage.googleapis.com/v1beta` | `/models` | Yes | Yes |
| **Cohere** | `https://api.cohere.com` | `/models` | Yes | Yes |
| **Vertex AI** | `https://REGION-aiplatform.googleapis.com/v1/projects/P/locations/L/publishers/google/models` | Not reported | Yes | Yes, via `:predict` |
| **Bedrock** | `https://bedrock-runtime.REGION.amazonaws.com` | Not reported | Family-dependent — see below | No |

Anything else can be added as a **registered protocol** by another plugin, without
touching this one. Full contract: [PROTOCOLS.md](PROTOCOLS.md).

### 8.1 Choosing a protocol

| Situation | Recommendation |
| --- | --- |
| Self-hosted gateway, Ollama, vLLM, LiteLLM | **OpenAI-compatible** — most gateways speak it |
| Claude with the richest tool support | **Anthropic** directly, or Bedrock/Vertex if procurement requires it |
| Google models on a Google Cloud project | **Vertex AI** (billing and IAM through GCP) |
| Google models with a simple API key | **Gemini** |
| AWS-resident workloads | **Bedrock** |
| Cohere models | **Cohere** |

### 8.2 Protocol detection

`auto` reads the endpoint host:

| Host contains | Detected protocol |
| --- | --- |
| `api.anthropic.com` | Anthropic |
| `generativelanguage.googleapis.com` | Gemini |
| `*-aiplatform.googleapis.com` | Vertex AI |
| `api.cohere.com` | Cohere |
| `bedrock-runtime.*` | Bedrock |
| anything else | OpenAI-compatible |

Pin the protocol explicitly when a gateway hides the vendor host.

### 8.3 Credentials

| Protocol | Credential | Where it goes |
| --- | --- | --- |
| OpenAI-compatible | `Authorization: Bearer <key>` | **API key** field, or `REDMINE_SENSEI_API_KEY` |
| Anthropic | `x-api-key: <key>` | same |
| Gemini | `x-goog-api-key: <key>` | same |
| Cohere | `Authorization: Bearer <key>` | same |
| Vertex AI | A Google OAuth **access token** | **API key** field (it is a token, not a key — it expires) |
| Bedrock | AWS SigV4 — no API key | **AWS region / access key / secret / session token** settings, or `REDMINE_SENSEI_AWS_*` environment variables |

Environment variables take precedence over stored values for every secret, which
lets you keep keys out of the database entirely. Stored secrets —
`api_key`, `aws_access_key`, `aws_secret_key`, `mcp_client_token`,
`qdrant_api_key` — are encrypted after save by `RedmineSensei::SettingsPatch`.

### 8.4 Bedrock: five model families

| Family | Native tools | Streaming | Notes |
| --- | --- | --- | --- |
| Claude | Yes | Yes | The best tool behaviour on Bedrock |
| Cohere | Yes | Yes | Native `tools` in the body |
| Titan | **No upstream** | Yes | AWS offers no tool use for Titan Text, so it keeps the JSON-envelope emulation — see §8.5 |
| Llama | Yes, via **Converse** | Yes | Native `toolConfig`: Bedrock normalises the request, so no prompt is bent |
| Mistral | Yes, via **Converse** | Yes | Native `toolConfig`, same path |

Signatures are generated after the request body is set, over a fixed header
allowlist (`content-type`, `host`, `x-amz-content-sha256`, `x-amz-date`,
`x-amz-security-token`), so Net::HTTP's own default headers cannot invalidate the
signature.

### 8.5 Tool calling on Bedrock: native, Converse, and one fallback

Three mechanisms, in order of preference:

| Path | Families | What is sent |
| --- | --- | --- |
| Native body | Claude, Cohere | The family's own `tools` field on `invoke` |
| **Converse** | Llama, Mistral | `POST /model/{id}/converse` with a standard `toolConfig.tools[].toolSpec`; the reply carries `toolUse` blocks |
| JSON envelope | Titan (and Llama/Mistral when Converse is off) | Tools listed in the prompt; a reply that is **exactly** `{"tool": "...", "arguments": {...}}` is read as a call |

Converse is the fix for what used to be emulation on Llama and Mistral: it is
AWS's own family-agnostic tool contract, so those models now receive a real tool
schema instead of a prompt instruction. It is on by default
(`bedrock_converse_tools`) and applies only when tools are actually offered;
a plain completion still uses `invoke`, and streaming always does, because
Converse streams a different event shape.

Two honest limits:

- **Streaming is not converted.** Converse applies to the non-streaming request the
  tool loop makes. Every streaming surface here is a chat, which sends no tools.
- **Not every Llama or Mistral build accepts `toolConfig`.** AWS decides per model
  id. If one rejects the request, turn `bedrock_converse_tools` off: that family
  falls back to the envelope rather than failing.

**The envelope, where it still applies.** Titan Text has no tool use in AWS at all,
so Sensei lists the tools in the prompt and accepts a reply that is exactly
`{"tool": "...", "arguments": {...}}`. Prose is never mistaken for one: the whole
reply must parse as that object, with a known tool name. Turn **Bedrock:
JSON-envelope tool calling** off to offer Titan no tools at all — it then answers in
one shot with no tool round trips.

### 8.6 Model detection

**Detect models** calls the provider's model-list endpoint and caches the answer
for one hour. Protocols that do not report a list (Bedrock, Vertex) leave the
field to you: type the model id exactly as the vendor documents it.

If the list is empty where it should not be, the endpoint or the key is wrong —
the same two causes as a failed run.

### 8.7 Failover

**Fallback model** is tried once when the main model is throttled (429), refuses,
or the connection fails. A wrong endpoint or key is never retried with a second
model, because that would only fail twice. The run's **Model** column shows which
one answered.

---

## 9. Settings reference

**Administration → Plugins → Redmine Sensei → Configure.** Every value below is
merged with `RedmineSensei::DEFAULT_SETTINGS` on read, so a missing key behaves as
its default rather than as `nil`.

### 9.0 The six tabs

The settings page is one form split into six tabs. The tab is part of the URL
(`?tab=provider`), so a link can open the page on a particular tab.

| Tab | Holds | Section |
| --- | --- | --- |
| **General** | Enabled, Mode | [§9.1](#91-core) |
| **Provider** | Endpoint, protocol, API key, model and model routing, sampling, AWS credentials, the Bedrock envelope switch | [§9.2](#92-provider), [§9.3](#93-model-routing), [§9.4](#94-bedrock) |
| **Behaviour** | Instructions, pending and journal limits, second pass, auto-apply floor, learning, tool limits, multi-agent, dry run | [§9.5](#95-analysis-behaviour) |
| **Retrieval** | Semantic context, embedding model, similarity, vector store, Qdrant | [§9.6](#96-retrieval-and-embeddings) |
| **MCP** | The endpoint switch, and the external-server client block | [§9.9](#99-mcp-and-external-data) |
| **Budget and retention** | Daily call and token limits, per-user questions, retention, prune | [§9.7](#97-cost-control), [§9.8](#98-retention) |

Three rules about the tabs, all deliberate:

- **Every tab is submitted.** The panels are hidden, never removed, because
  Redmine replaces the whole settings hash on save: a field that is not posted
  would be reset to its default. Nothing on this page is ever `disabled` for the
  same reason — a disabled field is not posted either.
- **Off means one tab.** While **Enable Sensei** is off, only **General** is
  offered and a warning says to tick it and Apply; the other five tabs appear
  afterwards. The panels are hidden, never removed, so nothing is reset on save.
- **Configured-but-incomplete is a notice, not a lock.** With Sensei on but the
  endpoint or model empty, a warning above the tabs links to **Provider**. The
  remaining fields stay editable, so a rule author can write instructions before
  the provider is bought.

### 9.1 Core

| Setting | Key | Default | What it does |
| --- | --- | --- | --- |
| Enabled | `enabled` | off | Master switch. With it off, no analysis starts and no issue is proposed. |
| Mode | `mode` | `default` | `default` = automation only; `ai-first` also opens the Ask panel and retrieval search. See [§10](#10-modes-default-and-ai-first). |

### 9.2 Provider

| Setting | Key | Default | What it does |
| --- | --- | --- | --- |
| Endpoint | `endpoint` | empty | Base URL of the provider. Per-protocol shapes are in [§8](#8-providers-and-protocols). |
| API key | `api_key` | empty | Sent as `Authorization: Bearer`, `x-api-key` (Anthropic) or `x-goog-api-key` (Gemini). Empty means use `REDMINE_SENSEI_API_KEY`. For Vertex it holds a Google OAuth access token; Bedrock ignores it. Encrypted at rest. |
| Protocol | `protocol` | `auto` | One of the six built-in formats, or `auto` to detect from the host. |
| Model | `model` | empty | Model name. **Detect models** lists what the provider reports. |
| Max output tokens | `max_output_tokens` | `1024` | Native Claude requires it; other protocols treat it as optional. |
| Temperature | `temperature` | `0.2` | Lower is more literal. Sensei wants literal. |
| Request timeout | `request_timeout` | `60` | Seconds before a call is abandoned and recorded as failed. |

### 9.3 Model routing

| Setting | Key | Default | What it does |
| --- | --- | --- | --- |
| Fast model | `model_fast` | empty | Used only by classification rules (tracker, category, priority). Empty means the main model everywhere. |
| Fallback model | `model_fallback` | empty | Tried once on 429, refusal, or connection failure. See [§11](#11-model-routing-and-second-pass-review). |

### 9.4 Bedrock

| Setting | Key | Default | What it does |
| --- | --- | --- | --- |
| AWS region | `aws_region` | empty | Falls back to the region in the `bedrock-runtime.REGION.amazonaws.com` host. `REDMINE_SENSEI_AWS_REGION` wins. |
| AWS access key / secret / session token | `aws_access_key`, `aws_secret_key`, `aws_session_token` | empty | SigV4 credentials. Secret encrypted at rest and readable only through `RedmineSensei.aws_credentials`. `REDMINE_SENSEI_AWS_ACCESS_KEY`, `_SECRET_KEY`, `_SESSION_TOKEN` take precedence. |
| Bedrock Converse tool calling on Llama and Mistral | `bedrock_converse_tools` | on | Native `toolConfig` through `/converse`. Turn it off for a model id that rejects `toolConfig`; that family then falls back to the envelope. See [§8.5](#85-tool-calling-on-bedrock-native-converse-and-one-fallback). |
| JSON-envelope tool calling | `bedrock_envelope_tools` | on | Prompt-emulated tool calls, used by Titan (no tool use in AWS) and by Llama/Mistral when Converse is off. See [§8.5](#85-tool-calling-on-bedrock-native-converse-and-one-fallback). |

### 9.5 Analysis behaviour

| Setting | Key | Default | What it does |
| --- | --- | --- | --- |
| System instructions | `system_instructions` | empty | Prepended to every prompt. House style, not rules. |
| Max pending proposals | `max_pending_proposals` | `3` | Per issue. Above this, analysis is skipped rather than piling up review work. |
| Max prompt journals | `max_prompt_journals` | `5` | How many recent journal entries are sent as context. |
| Learn from past decisions | `learn_from_feedback` | on | Put accepted and rejected proposals for the same rule in the prompt, with reasons. See [§23](#23-learning-from-past-decisions). |
| Examples per kind | `feedback_example_limit` | `5` | How many rejected and how many accepted examples are pasted in. 0 disables the block while leaving the setting on. |
| Second-pass review | `self_critique` | off | One extra call asking the model which of its own changes it still defends; the rest are dropped before review. See [§11.3](#113-second-pass-review). |
| Auto-apply confidence floor | `auto_apply_min_confidence` | `0` (off) | Percent. Auto-apply is refused when the model's lowest confidence is below this number. See [§19](#19-auto-apply-and-the-confidence-floor). |
| Multi-agent analysis | `multi_agent` | off | Splits a rule's allowed fields between worker calls and merges the answers. See [§24](#24-multi-agent-analysis). |
| Max tool calls | `max_tool_calls` | `4` | Tool round trips one analysis may make. 0 turns the tool loop off even when a rule names tools. |
| Tool timeout | `tool_timeout` | `5` | Seconds a single tool may run before it is killed and the run records the timeout. |

### 9.6 Retrieval and embeddings

| Setting | Key | Default | What it does |
| --- | --- | --- | --- |
| Semantic context | `semantic_context` | off | Embedding lookup for similar issues and possible duplicates. Needs `embedding_model`. |
| Embedding model | `embedding_model` | empty | For example `text-embedding-3-small`. Native Claude has none, so retrieval and semantic context are unavailable on that protocol. |
| Similarity threshold | `similarity_threshold` | `0.80` | Cosine similarity below which a neighbour is ignored. |
| Similar issues shown | `similarity_examples` | `5` | Neighbours pasted into the prompt and stored on the proposal. |
| Where vectors live | `vector_store` | `internal` | `internal` compares in Ruby inside the plugin table; `qdrant` mirrors to an external collection. See [§28](#28-embeddings-and-vector-stores). |
| Qdrant URL / collection / API key | `qdrant_url`, `qdrant_collection`, `qdrant_api_key` | empty / `redmine_sensei` / empty | Only used when vectors live in Qdrant. `REDMINE_SENSEI_QDRANT_URL`, `_COLLECTION`, `_API_KEY` take precedence. Key encrypted at rest. |

### 9.7 Cost control

| Setting | Key | Default | What it does |
| --- | --- | --- | --- |
| Dry run | `dry_run` | off | Nothing is written anywhere, even on approval. See [§20](#20-dry-run). |
| Archive the prompt on every run | `store_prompts` | off | Stores the exact messages sent, on the run row, so "what was sent" is answerable after the fact. Off by default: it is the largest and most sensitive column the plugin holds, and prune deletes it with the run. See [§38.3](#383-what-leaves-your-instance). |
| Daily call limit | `daily_call_limit` | `0` (unlimited) | Plugin-wide provider calls per day. |
| Daily token limit | `daily_token_limit` | `0` (unlimited) | Plugin-wide tokens per day. |
| Per-user daily questions | `user_daily_call_limit` | `0` (unlimited) | Ask-panel questions per person per day. |

### 9.8 Retention

| Setting | Key | Default | What it does |
| --- | --- | --- | --- |
| Retention days | `retention_days` | `90` | Diagnostics older than this are deleted by the prune task. |
| Last pruned | `last_pruned_at` | empty | Written by prune; shown on the rules screen. Internal — not editable. |

### 9.9 MCP and external data

| Setting | Key | Default | What it does |
| --- | --- | --- | --- |
| MCP enabled | `mcp_enabled` | off | Turns on the JSON-RPC endpoint at `/sensei_mcp`. See [§34](#34-mcp-endpoint-sensei-as-a-server). |
| Allow AI chat over MCP | `mcp_chat_enabled` | off | Adds the `ai_chat` tool to the MCP endpoint. It requires **Use Sensei chat**, counts against `user_daily_call_limit`, and uses the configured model and `max_output_tokens`. Off by default so publishing the proposal tools does not also publish raw model access. |
| MCP access token | `mcp_server_token` | empty | Bearer token other plugins use to call `/sensei_mcp`, in place of a Redmine API key. Filled by **Auto-generate MCP settings**; stored encrypted. |
| Use an external MCP server | `mcp_client_enabled` | off | Turns the client half on. Servers come from the **MCP servers** page and, optionally, from the JSON list below; both lists are additive. With this off nothing is consumed, whatever is configured. See [§35](#35-mcp-servers-sensei-as-a-client). |
| Additional MCP servers (JSON) | `mcp_client_servers` | `[]` | An optional JSON array for installations that cannot use the admin page. Each entry takes `url` (or `transport: "stdio"` with `command` and `arguments`), `token`, `prefix`, `instructions` and `enabled`. Entries are validated individually: one bad entry is logged and skipped, and the rest still load. Tokens here are encrypted on save, one per entry. |
| MCP client URL / token / timeout / prefix / cache minutes / read-only | `mcp_client_url`, `mcp_client_token`, `mcp_client_timeout`, `mcp_client_prefix`, `mcp_client_cache_minutes`, `mcp_client_read_only` | empty / empty / `5` / `mcp__` / `10` / on | Legacy client settings: endpoint, encrypted bearer token, seconds per request, name prefix for discovered tools, tool-list cache, and the read-only guard. |

### 9.10 Sweep limit and MCP instructions

Two settings sit on their own because they belong to a task and to an endpoint
rather than to a rule:

| Setting | Key | Default | Where | What it does |
| --- | --- | --- | --- | --- |
| Issues per sweep | `scheduled_batch_limit` | `50` | Budget tab | Upper bound on the analyses one scheduled sweep may queue. `rake redmine_sensei:triage LIMIT=n` overrides it for a single run |
| Instructions for MCP clients | `mcp_instructions` | empty | MCP tab | Returned by `initialize` to every MCP client, on every call, so editing it reaches the next client without a restart |

`mode_seen` is internal bookkeeping for the lazy mode-change reconciliation. Do
not edit it: changing it only makes the audit record a change that did not happen.

### 9.11 Validation and safety of settings

- Secrets are re-encrypted only when they do not already carry the plugin's
  encryption prefix, so saving the page twice never double-encrypts.
- A failure to encrypt never costs you the save: it is logged with
  `redmine_sensei:` and the value stays readable, exactly as before that feature.
- Changing **Mode** writes a `mode_changed` audit entry with the previous value,
  the new one, and who made the change.
- Every other plugin's settings page is untouched: the patch checks
  `params[:id] == 'redmine_sensei'` before doing anything.

---

## 10. Modes: Default and AI-first

Two controls, not one. **Enabled** is the on/off switch; **Mode** decides how far
the plugin reaches once it is on.

| | Default | AI-first |
| --- | --- | --- |
| Rules, proposals, review, revert | yes | yes |
| REST API and MCP | yes | yes |
| Skills screen and tool loop | yes | yes |
| The Ask panel in the project menu | no | yes |
| Retrieval search (`/projects/:id/sensei_search`) | no | yes |
| Inline completion | no | yes |
| Project health narrative | no | yes |

Closing a surface in Default is an extra gate, never a way around a permission: a
person still needs the permission for the page they are opening. An unknown or
missing mode reads as Default, so an installation upgraded from a version without
modes never lands in an undefined state, and every change of mode is written to
the audit trail as `mode_changed` with the previous value, the new one and who
made the change.

Choose **Default** when you want governed automation only. Choose **AI-first** when
people should also be able to ask questions and search the project's records.

⚠ Inline completion sends text you have not saved yet. If that is unacceptable for
a project, stay in Default, or do not grant **Use Sensei chat** — see
[§31](#31-inline-completion).

---

## 11. Model routing and second-pass review

Three optional settings change how the model is asked, not what it may write.

### 11.1 Fast model

A classification rule — one whose fields are only tracker, category and priority —
is answered with a single id, so it does not need the expensive model. Set **Fast
model** and those rules use it; rules that write text ignore it. The run still
records which model answered.

### 11.2 Fallback model

When the main model is throttled (429), refuses, or the connection fails, Sensei
tries the fallback model once. A wrong endpoint or key is never retried with a
second model, because that would only fail twice. The run's **Model** column shows
which one answered.

### 11.3 Second-pass review

With **Second-pass review** on, a second call shows the model its own proposed
changes and asks which it still defends; the rest are dropped before they reach
your queue. It fails open: if the second call errors or answers something
unparseable, the original proposal is kept, because the policy has already
validated it. It costs one extra request per proposal, so it is off by default.

| Setting state | Calls per proposal | Effect |
| --- | --- | --- |
| Off | 1 | Everything the policy accepted reaches review |
| On | 2 | The model's self-defended subset reaches review |

---

# Part III — Automation

## 12. Rules

A rule is the instruction plus the boundary: which event triggers it, which fields
the model may touch, and what it may spend. **Administration → Redmine Sensei**.

| Field | Meaning |
| --- | --- |
| Name | Shown in proposals, runs and the audit trail. |
| Project | Empty means every project with the module enabled. |
| Trigger event | `Issue created` — on the first save. `Issue updated` — when one of the six addressable fields changes (subject, description, priority, assignee, tracker, status); a comment alone does not trigger. `Issue scheduled` — never by a save; picked up by the sweep ([§21](#21-scheduled-analysis)). |
| Kind | What the rule produces: a field edit, a note, a report or a classification. |
| Skill | Optional. A bound skill supplies the instruction and its tools; this rule still decides which fields may change and what it writes to ([§26](#26-skills-and-tools)). |
| Target | *The issue* (default) or *Its project*. A project rule proposes the project's name, description and project custom fields, always with review. |
| Fields the AI may change | The whitelist. Anything the model returns outside it is dropped and recorded, never written. |
| Custom fields | Any issue custom field, offered as `cf_<id>`. See [§15](#15-custom-fields). |
| Tools | The read-only tools the analysis may use. |
| Stale days | `Issue scheduled` only: how long an issue must have been untouched to be swept. |
| Cooldown days | `Issue scheduled` only: skip an issue that already has a proposal from this rule inside this window. |
| Instruction | What the model is asked to do. Short, imperative, unambiguous. |
| Enabled | A disabled rule is skipped; its history stays. |
| Auto apply | Apply without review, but only when every accepted change is inside the auto-applyable subset. See [§19](#19-auto-apply-and-the-confidence-floor). |
| Daily call limit | Per rule. 0 defers to the plugin-wide limit. |
| Daily token limit | Per rule. 0 defers to the plugin-wide limit. |

A rule must allow at least one field; the form refuses to save otherwise.

### 12.1 The rules screen

| Element | Meaning |
| --- | --- |
| Yellow banner | Sensei is disabled or the provider is not configured. Nothing runs until both are resolved |
| **New rule** | Opens the rule form |
| **Run sweep** | Queues the scheduled sweep now ([§21](#21-scheduled-analysis)) |
| Rejection reasons, last 30 days | Counts per reason across all rules — a rule that keeps getting the same reason needs a clearer instruction, or a different model |
| Last run per rule | When the sweep last produced a run for that rule |

**Prune now** is not on this screen: it sits on the settings page next to **Last
pruned**, because a prune is maintenance on diagnostics, not a rule action
([§39.4](#394-retention-and-pruning)).

### 12.2 Rule design checklist

1. **One job per rule.** A rule that both triages and rewrites the description is
   two rules that are hard to reason about.
2. **Whitelist narrowly.** The policy can only protect what the rule disallows;
   leaving a field off is stronger than telling the model not to touch it.
3. **Say what to do when nothing applies.** *"Otherwise propose nothing."*
4. **Set a budget on noisy rules.** A per-rule daily call limit turns a runaway
   trigger into a bounded one.
5. **Start with auto-apply off.** Turn it on only after a week of approvals that
   needed no edit ([§19](#19-auto-apply-and-the-confidence-floor)).
6. **Reject with a reason.** It is the cheapest training signal you have
   ([§23](#23-learning-from-past-decisions)).

### 12.3 How many rules one issue may trigger

One job is enqueued per issue event, not per rule: ten matching rules still enqueue
one job. Inside that job each matching enabled rule is evaluated, subject to
budgets and the pending-proposal limit.

---

## 13. Writing an instruction that works

- Name the condition and the action: *"If the subject has no project prefix, add
  it."*
- Say what to do when nothing applies: *"Otherwise propose nothing."* This stops
  the model inventing changes.
- Do not restate Redmine's rules. The policy and the workflow already enforce
  them, and a model cannot be trusted to.
- Keep it short. Long instructions drift.

| Good | Why |
| --- | --- |
| *"If priority is empty and the description mentions a production outage, set priority to Urgent. Otherwise propose nothing."* | Condition, action, and the no-op case |
| *"Rewrite the description into: Context, Steps, Expected, Actual. Keep every fact."* | Structure and a constraint on content |
| *"Classify into one tracker. Do not write text."* | Matches a classification rule's shape |

| Bad | Why |
| --- | --- |
| *"Make this issue better."* | No condition, no bound, no no-op case |
| *"You are a helpful assistant…"* | Role framing without a task |
| *"Fix it if the workflow allows."* | Asks the model to reason about permissions it cannot see |

---

## 14. Classification rules

A rule that only allows **Tracker**, **Category** and **Priority** is a
classification rule: the answer is one id per field, with nothing written. Point
**Fast model** at a cheap model and this becomes the lowest-cost automation in the
plugin — the one worth running on every new issue.

Category ids are validated against the issue's own project, so a category from
another project is refused rather than written.

| Property | Classification rule | Text rule |
| --- | --- | --- |
| Fields | tracker, category, priority | description, subject, notes |
| Typical model | fast/cheap | capable |
| Typical trigger | `Issue created` | `Issue updated`, `Issue scheduled` |
| Auto-apply candidacy | none (only description, priority and assignee are auto-applyable) | description only |

---

## 15. Custom fields

Any issue custom field can be addressed by a rule. It appears in the rule form
under **Custom fields** and is stored as `cf_<id>`, matching Redmine's own
parameter naming.

Sensei validates a custom field value with the format's own validator — the same
check Redmine runs on save — and only offers list and enumeration choices that
exist. Multi-value fields are compared as sorted lists, so reordering does not
produce a phantom change.

Project, user and time-entry custom fields are out of scope; only issue custom
fields are addressable.

---

## 16. The proposal screen

**Redmine Sensei → Proposals**, also reachable from the project menu.

![The proposals queue](images/proposal-review.png)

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

### 16.1 Reading a proposal

| Panel | What it tells you |
| --- | --- |
| **Overview** | Issue, rule, model, creation time, the model's lowest confidence, and the rejection reason if there is one |
| **Rationale** | The model's explanation, in its own words |
| **Changes** | One row per field: the value now, the value proposed, and the model's confidence for that field as a percentage |
| **Possibly related issues** | Neighbours above the similarity threshold, with their score. Sensei never creates a duplicate relation — that is your decision |
| **Decision** | Approve with an optional note, reject with a reason, or revert when applied |
| **Audit log** | Every action on this proposal, who did it, when, and the JSON detail behind it |

### 16.2 Status meanings

| Status | Meaning | What you can do |
| --- | --- | --- |
| `pending` | Waiting for a decision | Approve, reject |
| `applied` | Written to the issue | Revert |
| `rejected` | Declined with a reason | Nothing; the reason is recorded |
| `reverted` | Applied, then undone | Nothing |
| `stale` | The issue changed after the proposal was made | Nothing; run the analysis again |

---

## 17. Approving, rejecting and reverting

### 17.1 Approve

Writes the change as you, so Redmine enforces your permissions and the workflow
transitions. Before writing, Sensei re-reads the issue and compares it with the
recorded baseline:

- If someone else changed a field in the proposal since it was made, the apply is
  refused and the proposal becomes `stale`. Nothing is written.
- If Redmine would silently drop a field — read-only for you, workflow step not
  allowed — the apply fails and names the fields. Sensei never writes a partial
  change set on purpose.
- With **Dry run** on, approval is refused outright.

The journal entry Sensei adds carries your name and a note pointing at the
proposal.

### 17.2 Reject

Stores who rejected it, the optional note, and one reason:

| Reason | Use it when |
| --- | --- |
| Wrong value | The field choice was right, the value was not. |
| Bad wording | Text is clumsy or unclear. |
| Hallucinated | The model invented something not in the issue. |
| Not needed | The change was unnecessary this time. |
| Other | Anything else — say why in the note. |

Only a pending proposal can be rejected. The reason feeds **Rejection reasons, last 30 days**
on the rules screen: a rising *hallucinated* count means the model or the
instruction is at fault, an even spread usually means the rule fires too often.

### 17.3 Revert

Available on an applied proposal. Restores the recorded before-values, and only
while the issue still matches what Sensei wrote — if someone edited the field
afterwards, revert is refused and nothing changes. Revert is allowed even with dry
run on, because it undoes a write that happened before the switch.

### 17.4 What a proposal cannot do

| Attempt | Result |
| --- | --- |
| Write a field the rule did not allow | Field dropped, reason recorded in the run |
| Write an id that does not exist or is not assignable | Field refused, reason recorded |
| Write a field you cannot edit | Apply fails, nothing written |
| Write after someone else edited the issue | Proposal becomes `stale`, nothing written |
| Write twice | The second apply is refused; only a pending proposal applies |
| Widen its own scope through a skill or tool | Impossible: the rule's whitelist is applied after the model answers |

---

## 18. Bulk review

Tick several pending proposals, choose **Approve and apply** or **Reject**, and
press **Apply to selected**. The counter next to the button shows how many are
selected; the button is disabled until at least one is. A reject applies the same
reason to every selected proposal, and the note must be written accordingly.

Bulk actions are all-or-nothing per proposal, not per batch: the response names
what succeeded and what failed, with the reason for each failure.

| Situation | Result |
| --- | --- |
| One proposal in the batch is stale | That one fails with a reason; the others still apply |
| You lack review permission on one project | That one fails; the others still apply |
| Dry run is on | Every apply fails with the dry-run reason |

---

## 19. Auto-apply and the confidence floor

**Auto apply** applies without review — but only when **every** accepted change is
inside the auto-applyable subset:

| Field | Auto-applyable |
| --- | --- |
| `description` | Yes |
| `priority_id` | Yes |
| `assigned_to_id` | Yes |
| `subject` | No |
| `tracker_id` | No |
| `status_id` | No |
| `notes` | No |
| `cf_<id>` | No |
| Project name / description / project custom fields | No — a project write always waits for review |

Anything outside that subset keeps the proposal pending even with auto-apply on.

**Auto-apply confidence floor** (`auto_apply_min_confidence`) adds a second gate:
if the model's lowest confidence for the proposal is below the floor, auto-apply
is refused and the proposal waits for a person. 0 disables the floor.

| Floor | Effect |
| --- | --- |
| `0` | Confidence is ignored |
| `60` | Anything the model is less than 60 % sure about waits |
| `90` | Only near-certain auto-applies go through; expect most to wait |

`auto_apply` acts as the rule's author, so the author's permissions are the ones
Redmine checks. A rule author without edit rights on the project will see applies
fail with the field names.

⚠ Auto-apply is a governance decision, not a performance one. Run a week with it
off, read the rejection reasons, then enable it on the calmest rule you have.

---

## 20. Dry run

**Settings → Dry run.** With it on:

- Analysis still runs and proposals are still created, so you can see what the
  model would do and how the policy judges it.
- Approve is refused, `auto_apply` is refused, and no issue is ever written.
- Revert remains available, because it only undoes a write from before the switch.

Use it to evaluate a new instruction on real issues without risk. Turn it off when
you trust the rule.

| Dry run | Proposal created | Apply | Auto-apply | Revert |
| --- | --- | --- | --- | --- |
| off | yes | yes | per rule | yes |
| on | yes | refused | refused | yes |

---

## 21. Scheduled analysis

An `Issue scheduled` rule is never triggered by a save. It is picked up by the
sweep, which you run one of three ways:

- The **Run sweep** button on the rules screen.
- `rake redmine_sensei:triage` (cron entry point).
- Any external scheduler calling that task.

The sweep selects issues that are open, visible to the rule's author, untouched
for `stale_days`, in the rule's project or in projects that enabled the module, and
without a proposal from the same rule inside `cooldown_days`. It stops at the
plugin's batch limit, 50 by default (`scheduled_batch_limit`, or `LIMIT=n` on the
task).

A typical cron entry:

```cron
30 2 * * * cd /path/to/redmine && RAILS_ENV=production bin/bundle exec rake redmine_sensei:triage   # your Redmine home directory (or $REDMINE_HOME)
```

There is no in-process timer. If the cron entry is missing, nothing is swept — that
is a monitoring concern, not a silent failure: the rules screen shows the last run
per rule.

### 21.1 Stale days and cooldown days

| Setting | Meaning | Typical |
| --- | --- | --- |
| Stale days | Minimum age since the last change before an issue is a candidate | 14 |
| Cooldown days | Do not propose again for the same issue from this rule inside this window | 7 |

An issue with no change for 13 days and `stale_days = 14` is not swept. An issue
proposed 3 days ago with `cooldown_days = 7` is skipped even if still stale.

---

## 22. Budgets and quotas

Two limits, at two levels, counted from the run table:

| Level | Where | Counts |
| --- | --- | --- |
| Plugin | Settings → Budget tab → Daily call / token limit | Every rule, every project |
| Project | Project menu → **Sensei budget** | Every rule in that project |
| Rule | Rule form → Daily call / token limit | That rule |

They are checked narrowest-first — project, then rule/plugin — so the skip message
names the ceiling that actually stopped the run. A project row with both numbers at
0 is not a ceiling at all, and a project without a row inherits the plugin budget,
which is what every installation had before project budgets existed. The project
page shows today's calls and tokens from the same rows the gate counts, so it
cannot disagree with it. Editing it needs **Manage Sensei budget** on the project.

A rule limit of 0 defers to the plugin limit; a plugin limit of 0 means unlimited.
Only runs that actually called the provider are counted — `skipped` runs are not, so
a spent budget cannot be eaten by skips.

When a limit is reached the analysis is recorded as `skipped` with the reason and no
call is made. Nothing is queued to retry: the next trigger after the counter resets
is the next chance.

### 22.1 Ask-panel quota

**Per-user daily questions** (`user_daily_call_limit`) caps the interactive calls one
person may make per day, counted in the usage table on the runs screen: Ask-panel
questions, inline completions, and project-health summaries. Inline completion counts
against the same limit, so a long editing session can exhaust it. The counter is
incremented after a call succeeds **or** fails, because a failed call still cost a
request.

| Limit | Applies to | Resets |
| --- | --- | --- |
| `daily_call_limit` | Every provider call from rules | Start of the day |
| `daily_token_limit` | Tokens across rules | Start of the day |
| Rule-level limits | That rule only | Start of the day |
| `user_daily_call_limit` | One person's questions, completions and health summaries | Start of the day |

A spent per-user quota does not blank a page: the Ask panel answers with a notice,
and the project health report falls back to the plain sentence built from its own
figures.

### 22.2 Sizing a budget

1. Run one analysis by hand and read the token counts on the runs screen.
2. Multiply by the number of issues you expect per day.
3. Set the plugin limit somewhat above that; set noisy rules lower.
4. Watch for `skipped` runs whose message is a budget message — that is the signal
   to raise the limit or narrow the trigger.

---

## 23. Learning from past decisions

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
**Examples per kind** setting caps how many of each are pasted in; 0 turns the block
off while leaving the setting enabled. Turn **Learn from past decisions** off
entirely if you would rather the model saw nothing but the current issue.

Only the rule's own history is used, never another rule's, and only the field
values — never the issue text of the proposals it came from.

| Signal | What it teaches |
| --- | --- |
| Accepted example | House style, acceptable values, expected shape |
| Rejected — wrong value | The correct value for that situation |
| Rejected — hallucinated | What does not exist in this project |
| Rejected — not needed | When to propose nothing |
| Rejected — bad wording | Tone and phrasing |

---

## 24. Multi-agent analysis

**Multi-agent analysis** (`multi_agent`) splits the fields a rule allows between
worker calls and merges the answers. It exists to keep each prompt small and
focused when a rule writes several independent fields.

| Property | Behaviour |
| --- | --- |
| Planning | The allowed fields are grouped (text, references, project, other) and one worker is assigned per group |
| Execution | Each worker may propose only its own group's fields |
| Merge | First writer wins per field, so a field is never written by two workers |
| Failure | A failing worker is tolerated; the other workers' fields still form the proposal |
| Safety | The policy filter and the approval path are unchanged, so multi-agent cannot widen what a rule may change |
| Cost | One call per group, so more calls than a single prompt |

Use it when a rule writes both text and structured fields and the single-prompt
answer is shallow on one of them. For a single-field rule it only adds cost.

---

## 25. The issue page block

At the bottom of an issue, the **Sensei proposals** block lists up to five pending
proposals for that issue with the change table and, for reviewers, Approve and
Reject buttons. Users with **Run Sensei analysis** also get **Analyze now**, which
runs every enabled rule of the project against this issue immediately and returns
the proposals it created.

The block is read-only for observers and invisible to users without the view
permission.

| Permission | Sees the block | Can approve/reject | Sees **Analyze now** |
| --- | --- | --- | --- |
| None | No | — | — |
| View Sensei proposals | Yes, read-only | No | No |
| Review Sensei proposals | Yes | Yes | No |
| Run Sensei analysis | Yes | No | Yes |
| Both review and run | Yes | Yes | Yes |

---

# Part IV — Knowledge and the assistant

## 26. Skills and tools

**Administration → Sensei skills.** A skill names a capability: an instruction, the
read-only tools it may use, and a few examples. Two sources appear on the same
page:

- **From plugins** — registered by code, listed read-only. Editing them here would
  be a lie that a reload would erase.
- **From the database** — created and edited by an administrator. A database skill
  cannot use the key of a code skill.

From the list you can:

| Action | What it does |
| --- | --- |
| **Projects** (the number in that column) | Choose which projects may use this skill. No tick means the skill is unusable there, including test invoke. |
| **Run** (test invoke) | Run the skill once against an issue and a rule. It shows what the model proposed, what the policy accepted, dropped and refused — and stores nothing. |
| **Edit**, **Delete** | Database skills only |

A new skill starts enabled in **no** project. Tick the projects that should have it;
the selection is saved as a whole, so unticking removes it.

### 26.1 Built-in tools

| Tool | Reads |
| --- | --- |
| `search_issues` | Issues matching a query, filtered to what the caller may see |
| `read_issue` | One issue's fields and recent journals |
| `list_versions` | The project's versions |
| `assignable_users` | Users assignable in the project |
| `read_wiki_page` | One wiki page |
| `find_related` | Issues related to a given issue |

Every tool is read-only and reads through the same visibility as the person running
the analysis. A rule names the tools its analysis may use; **Max tool calls** and
**Tool timeout** cap the loop. The tool loop refuses any tool that is not read-only,
including tools discovered from an external MCP server.

Full reference, including how to register a skill from another plugin:
[SKILLS.md](SKILLS.md).

### 26.2 Rule and skill together

| Comes from | Rule | Skill |
| --- | --- | --- |
| Instruction | The rule's own | The skill's, when bound |
| Tools | The rule's tool list, capped by settings | The skill's declared tools |
| Whitelist | The rule | Never |
| Budgets | The rule | Never |
| Approval | Always the same review path | — |

---

## 27. The retrieval index

**Project menu → Ask about this project → Search**, or
`/projects/:project_id/sensei_search`. AI-first mode only; needs **View Sensei
proposals**.

The index is built explicitly — nothing embeds your issues in the background:

```sh
RAILS_ENV=production bin/rails redmine_sensei:index PROJECT=my-project
```

Until it runs, search returns nothing rather than an error. Results are issues,
comments and wiki pages, ordered by cosine similarity, and every result is filtered
by what you may see **before** the comparison happens, so a private issue cannot
surface — not even as a score.

Re-run `redmine_sensei:index` after a bulk import. It costs one embedding call per
record, which is why it is a command and not a callback.

| Task | Command | Cost |
| --- | --- | --- |
| Index one project | `redmine_sensei:index PROJECT=identifier` | One embedding call per record |
| Index every active project | `redmine_sensei:index` | One call per record, all projects |
| Query from the console | `redmine_sensei:search Q="text" PROJECT=identifier` | One embedding call per query |

### 27.1 What is indexed

| Record | Included |
| --- | --- |
| Issue subject and description | Yes |
| Issue comments (journals) | Yes |
| Wiki pages | Yes |
| Attachments | **Text formats only** — `.txt`, `.text`, `.md`, `.markdown`, `.csv`, `.log`, `.json`, `.yml`, `.yaml`, read up to 20 kB. A PDF, DOCX or image is skipped, not sent as bytes: the plugin adds no parser and guessing would embed binary noise |
| Time entries, projects | No |

---

## 28. Embeddings and vector stores

Vectors are produced by the provider's embeddings endpoint. Two stores are
available; the choice changes where the comparison happens, never what a user may
see.

| Setting | Store | Comparison | When to choose it |
| --- | --- | --- | --- |
| `internal` (default) | The plugin's own index table | In Ruby, inside Redmine | Small to medium instances; zero extra infrastructure |
| `qdrant` | Mirrored to a Qdrant collection | Asked of Qdrant | Large indexes, or an existing Qdrant deployment |

| Property | Internal | Qdrant |
| --- | --- | --- |
| Source of truth | The plugin table | Still the plugin table — Qdrant is a mirror |
| Network requirement | None | HTTPS to `qdrant_url` |
| Failure behaviour | — | A Qdrant failure returns nil and the search falls back to the internal comparison |
| Credentials | none | `qdrant_api_key`, encrypted at rest; `REDMINE_SENSEI_QDRANT_API_KEY` wins |
| Point identity | Row id | Local `sensei_index_entries.id`, so a result maps back to a Redmine record |

Embeddings are unavailable on the **native Anthropic** protocol — Claude has no
embeddings endpoint. Use another protocol for embeddings or leave retrieval off.
Vertex AI embeddings are supported via `:predict`.

---

## 29. Semantic context and possible duplicates

Turn on **Semantic context**, set an **Embedding model**, and Sensei will, for each
analysis, ask the provider to embed the issue and compare it with up to 500 other
issues in the same project that the rule's author may see.

- Neighbours above the **Similarity threshold** appear on the proposal under
  **Possibly related issues**, with their score. Sensei does not create a Redmine
  duplicate relation — that is your decision, with its own audit trail.
- The same neighbours go into the prompt, which is what makes the model answer in
  the vocabulary of this project instead of generic English.

Vectors are cached per issue and refreshed when the issue changes, so an untouched
issue costs nothing after the first analysis. Nothing here needs a database
extension, and every failure — no model, no endpoint, a provider without
`/embeddings`, a network error — simply means the analysis runs without semantic
context.

A threshold of 0.80 is a reasonable start; raise it towards 0.90 if you see
unrelated issues being suggested.

| Threshold | Effect |
| --- | --- |
| 0.70 | Loose; more neighbours, more noise in the prompt |
| 0.80 | Default; a sensible balance |
| 0.90 | Strict; near-duplicates only |

---

## 30. The Ask panel

**Project menu → Ask about this project.** Available in AI-first mode to anyone
holding **Use Sensei chat** on that project. One conversation per person per
project; reopening the page shows the earlier questions and answers.

![The Ask panel](images/ask-panel.png)

What the panel does:

- turns your question into a retrieval query, keeps the records **you** may read,
  and pastes their titles and snippets into the prompt;
- answers with citations, each one a record that exists and that you can open;
- stores the question and the answer in the conversation;
- shows the answer **as it is written**, instead of after the whole reply. Without
  JavaScript, or on a browser without stream support, the panel falls back to the
  ordinary submit and the answer appears on the next page.

What it never does:

- it does not write to an issue. If the model suggests a change, the change becomes
  a normal **pending proposal** — same whitelist, same policy, same reviewer — and
  the answer links to it;
- it does not answer from records you cannot read, and a citation you are not
  allowed to see is never listed;
- it does not invent an issue to attach a proposal to: a proposal is only created
  when an enabled rule of the project exists and at least one field survives the
  policy.

If answers stop, check in this order: the plugin is enabled and in AI-first mode;
the provider is configured; the **Per-user daily questions** limit has not been
reached.

---

## 31. Inline completion

While you type an issue description in AI-first mode, Sensei may offer a
continuation after a short pause. It appears under the field; press **Tab** to
accept it, or keep typing to ignore it.

- It needs **Use Sensei chat** on the project, and the plugin must be in AI-first
  mode. Otherwise nothing is offered and nothing is sent.
- Tab is only intercepted while a suggestion is on screen; Shift+Tab, Ctrl+Tab and
  Alt+Tab always move focus normally.
- It counts against the same per-user daily limit as a question, so a long afternoon
  of editing can exhaust the limit.
- ⚠ This is the only feature that sends text you have not saved yet. If that matters
  for a project, leave it in Default mode or do not grant **Use Sensei chat**.
- The wiki editor is covered too: it is the same endpoint and the same gating, and
  Tab behaves identically.

---

## 32. Project health report

**Project health** in the project menu. It shows, for a window of days you choose:

![The project health report](images/project-health.png)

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

---

# Part V — Integrations

## 33. REST API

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
| `/projects/:id/sensei_chat/stream.json` | POST | Use chat permission; server-sent events, one answer streamed |
| `/sensei_completions.json` | POST | Use chat permission; inline completion, metered per user |
| `/projects/:id/sensei_report.json` | GET | View Sensei reports, AI-first only |

JSON requests authenticate with a Redmine API key and require **REST API** to be
enabled in Redmine's settings. The payload includes `rejection_reason`, `null` until
a proposal is rejected. Full request and response shapes: [API.md](API.md).

### 33.1 Two things the API cannot do

| Attempt | Result |
| --- | --- |
| Approve a proposal the UI would refuse (stale, dry run, permission) | The same refusal, with the same reason |
| Write an issue directly | No endpoint exists |

---

## 34. MCP endpoint: Sensei as a server

When **MCP enabled** is on, `POST /sensei_mcp` speaks JSON-RPC 2.0 with four tools:
`list_proposals`, `get_proposal`, `approve_proposal`, `reject_proposal`. It uses
Redmine API keys and the same project permissions as the UI. Anonymous callers get a
JSON error, not a login page. Turn it off when no MCP client needs it.

A fifth tool, `ai_chat`, is offered only while **Allow AI chat over MCP**
(`mcp_chat_enabled`) is on. It takes `prompt` (required) and `system` (optional),
returns `{text, model}`, requires the `use_sensei_chat` permission, and counts
against `user_daily_call_limit` exactly like a question in the Ask panel. It reads
no project records and writes nothing.

**Auto-generate and XML export.** On the MCP tab, **Auto-generate MCP settings**
fills the access token field and ticks **MCP endpoint** and **Allow AI chat over
MCP**; press **Apply** to save. The token is stored encrypted and accepted as
`Authorization: Bearer …`, naming the same administrator account as an OAuth
token, but it reaches only `ai_chat` — the proposal tools and attachment
resources refuse it. **Download settings as XML** sends the saved server-mode
settings (endpoint, switches, instructions, token, model and limits) as
`sensei_mcp_settings.xml`, with the token in clear text so the file works as a
credential when uploaded to another plugin — treat the file as a secret. The
download is refused until a token has been generated and saved, and is sent
with `Cache-Control: no-store`.

### 34.1 OAuth2 for the MCP endpoint

Besides a Redmine API key, `POST /sensei_mcp` accepts an OAuth2 bearer token:

1. `POST /sensei_mcp/register` with `{"client_name": "…"}` returns a `client_id` and
   a `client_secret`. The secret is shown **once** and stored only as a hash.
2. `POST /sensei_mcp/token` with `grant_type=client_credentials`, `client_id` and
   `client_secret` returns `{"access_token": …, "token_type": "Bearer",
   "expires_in": 3600}`. The token is stored hashed and expires by itself.
3. Send it as `Authorization: Bearer <token>` on `POST /sensei_mcp`.

`initialize` also returns an `instructions` field taken from the plugin settings on
every call, so editing that text reaches the next client without a restart.

### 34.2 What a connected client can do

| Tool | Requires |
| --- | --- |
| `list_proposals` | View Sensei proposals on the affected project |
| `get_proposal` | View Sensei proposals |
| `approve_proposal` | Review Sensei proposals |
| `reject_proposal` | Review Sensei proposals |
| `ai_chat` (only with `mcp_chat_enabled`) | Use Sensei chat, and the per-user daily question limit |

⚠ The MCP endpoint is an approval surface. Treat an OAuth client secret like a
reviewer's password: it can approve changes.

---

## 35. MCP servers: Sensei as a client

**Administration → MCP servers** turns Sensei from an MCP provider into an MCP
consumer as well. Each row is one external server; any number can be configured.

| Field | What it means |
| --- | --- |
| Name | Label only. Letters, digits, hyphen, underscore — it becomes part of every tool name, so it has to survive that. |
| Transport | `Streamable HTTP` talks to a URL; `stdio` spawns a command and speaks JSON-RPC over its pipes. |
| Server URL | Required for HTTP, for example `https://mcp.example.com/mcp`. |
| Command / Arguments | Required for stdio; one argument per line. |
| Access token | Sent as a Bearer token over HTTP, encrypted at rest. `REDMINE_SENSEI_MCP_TOKEN` takes precedence. |
| Tool prefix | Every discovered tool is registered as prefix + name, so two servers cannot collide. Default `mcp__`. |
| Cache minutes | How long the tool list is reused before the server is asked again. Default 10. |
| Timeout | Seconds per request, or per stdio answer. |
| Instructions | Free text describing how to use that server's tools. It is prepended to the prompt **only** when one of that server's tools is offered. |
| Register tools read-only | On by default. Turning it off does not grant writes: the tool loop refuses any tool that is not read-only, so the remote tools simply become unusable. Leave it on. |
| Enabled | Off stops the server being used without deleting its configuration. |

**Test connection** asks the server for its tool list right now and shows what it
really serves — the honest answer, rather than what the configuration claims.

Discovery happens on first use, never at boot, so a server that is down cannot stop
Redmine from starting. A failure is logged and skipped.

**Add MCP clients.** The **Add MCP clients** card on the same page is a repeater:
**Add MCP client** appends a row with Name, Server URL, Access token and Tool
prefix; add as many rows as needed and press **Save MCP clients** to create them
in one request. Name and prefix are filled from the URL when left empty
(`https://mcp.example.com/mcp` → `mcp` / `mcp__`), blank rows are skipped, and each
row is validated on its own so one bad row cannot block the valid ones. Prefixes
must be unique across servers: two servers sharing a prefix would register the
same tool names and the second would overwrite the first.

### 35.0 Several servers, and the JSON alternative

Any number of servers can be configured at once. The rows on this page and the
**Additional MCP servers (JSON)** field on the MCP tab are **added together**, so
one installation can mix the two. Each server keeps its own prefix, and a tool is
registered as `prefix + name`, which is what stops two servers from colliding.

```json
[
  {"name": "issues", "url": "https://mcp.example.com/issues", "prefix": "issues__",
   "token": "...", "instructions": "Look up and read issues."},
  {"name": "local", "transport": "stdio", "command": "ruby", "arguments": ["server.rb"],
   "prefix": "local__", "enabled": true}
]
```

| Field | Required | Meaning |
| --- | --- | --- |
| `url` | HTTP only | Streamable HTTP endpoint |
| `transport` | no | `http` (default) or `stdio` |
| `command`, `arguments` | stdio only | The process to spawn; arguments may be an array or a space-separated string |
| `token` | no | Bearer token, encrypted on save per entry |
| `prefix` | no | Tool-name prefix; `mcp__` when omitted. Must be unique across servers |
| `instructions` | no | Prepended only when one of that server's tools is offered |
| `enabled` | no | `false` or `"0"` skips the entry |

Three behaviours worth knowing:

- **One bad entry does not hide the others.** Each is validated alone; an
  unparsable entry is logged and skipped.
- **Unparsable JSON is ignored, not fatal.** The whole list is skipped and a
  warning is logged, so a typo cannot stop an analysis.
- **The switch still governs.** Nothing in the JSON list is used while **Use an
  external MCP server** is off.

### 35.1 Validation rules

| Field | Rule |
| --- | --- |
| Name | Present, unique, letters/digits/hyphen/underscore only |
| Prefix | Unique across servers; letters, digits, hyphen, underscore |
| Transport `http` | A server URL is required |
| Transport `stdio` | A command is required; arguments are optional, one per line |
| URL | Required to be a URL for HTTP servers; nullable for stdio |

### 35.1.1 Importing an XML document

The **Import from an XML file** card on the same page accepts a document another
plugin exports — the `<agile-mcp version="1">` file from Agile, or any
`<…-mcp version="1">` document with a `<server><endpoint>` and an
`<auth><token>` (or `<api-key>`). Choose the file, then **Preview** shows the
name, URL, prefix and a masked token without storing anything; **Create server**
saves the row. The name
comes from the root element (`agile-mcp`), the prefix from its first part
(`agile__`), and a second import of the same document gets a numbered name rather
than being refused. A `<!DOCTYPE>` or `<!ENTITY>` is refused outright and the
parse is strict with no network access, so a hostile document cannot read files
or call out. An OAuth-only document is refused: a server row holds a bearer token,
not a client secret.

### 35.2 Failure behaviour

| Situation | Result |
| --- | --- |
| Server unreachable at first use | Logged, tools not registered, analysis continues without them |
| Server returns no tools | Same |
| stdio child exits non-zero | stderr is surfaced in the log so you see why |
| Tool exceeds its timeout | The call is killed and recorded; the loop continues |
| Tool is not read-only | The loop refuses it |

---

## 36. Command line

| Task | Use |
| --- | --- |
| `rake redmine_sensei:stats` | Proposal and run counts. First check when something looks wrong. |
| `rake redmine_sensei:models` | List the models the configured provider reports. |
| `rake redmine_sensei:triage` | Queue the scheduled sweep. The cron entry point. `LIMIT=n` caps analyses. |
| `rake redmine_sensei:prune` | Delete diagnostics and never-applied proposals older than the retention setting. |
| `rake redmine_sensei:locales LOCALE=de VERBOSE=1` | Report which translation keys a locale still misses. |
| `rake redmine_sensei:evaluate` | Replay recorded model answers through the real pipeline and report per-case pass/fail. Runs in CI. `CASES=path` selects a fixture. |
| `rake redmine_sensei:index PROJECT=identifier` | Build the retrieval index for one project, or every active project. Costs one embedding call per record. |
| `rake redmine_sensei:search Q="text" PROJECT=identifier` | Query the index from the console, with the same visibility filter as the screen. |

Prune is destructive for diagnostics only: it deletes runs and proposals that were
never applied. Applied proposals and their audit entries are kept, because they are
the record of what happened to an issue.

---

# Part VI — Assurance and operations

## 37. Permissions and access control

Granted per role, per project, at **Administration → Roles and permissions**.

| Permission | Grants | Scope |
| --- | --- | --- |
| `view_sensei_proposals` — View Sensei proposals | Read proposals, changes and audit trail | Project module |
| `review_sensei_proposals` — Review Sensei proposals | Approve, reject, revert | Project module |
| `run_sensei_analysis` — Run Sensei analysis | Analyze now on an issue | Project module |
| `use_sensei_chat` — Use Sensei chat | The Ask panel, its live answer stream, and inline completion | Project module |
| `view_sensei_reports` — View Sensei reports | The project health report | Project module |
| `manage_sensei_budget` — Manage Sensei budget | The project's daily call and token ceiling | Project module |
| Plugin administration | Settings, rules, budgets, prune, MCP switches, skills, MCP servers | Redmine admin only |

Two rules worth knowing:

- Approving does not bypass Redmine. If your role cannot edit that field, or the
  workflow forbids the transition, the apply fails and says so.
- `auto_apply` acts as the rule's author, so the author's permissions are the ones
  Redmine checks.

### 37.1 Visibility of data, not just of screens

| Data | Filtered by |
| --- | --- |
| Proposals on an issue | Your project permission plus the issue's own visibility |
| Comments pasted into a prompt | `Journal.visible` for the **rule's author** |
| Neighbouring issues pasted into a prompt | `Issue.visible` for the rule's author |
| Retrieval results | The caller's visibility, applied **before** the similarity comparison |
| Citations in an Ask answer | The caller's visibility |
| Tool results | The caller's visibility, for every built-in tool |

### 37.2 Permission matrix by task

| Task | Admin | Reviewer | Observer | Chat user | Report reader |
| --- | --- | --- | --- | --- | --- |
| Configure provider | ✓ | | | | |
| Create a rule | ✓ | | | | |
| Run **Analyze now** | ✓ | | | | |
| Approve / reject / revert | ✓ | ✓ | | | |
| Read proposals | ✓ | ✓ | ✓ | | |
| Ask a question | ✓ | | | ✓ | |
| Inline completion | ✓ | | | ✓ | |
| Project health | ✓ | | | | ✓ |

---

## 38. Security and data handling

Full reference: [SECURITY.md](SECURITY.md).

### 38.1 Trust boundaries

| Boundary | Treatment |
| --- | --- |
| Issue content | Untrusted **input**. It reaches the model, never the database as an instruction |
| Model output | Untrusted **output**. Parsed into a proposal; never executed |
| Tool output | Untrusted. Read-only, visibility-filtered, and capped by `max_tool_calls` |
| External MCP server | Untrusted. Read-only tools only; failure is skipped, never fatal |
| Stored secrets | Encrypted at rest after save; environment variables take precedence |

### 38.2 Credential handling

| Secret | Stored as | Precedence |
| --- | --- | --- |
| Provider API key | Encrypted setting | `REDMINE_SENSEI_API_KEY` |
| AWS access key / secret / session token | Encrypted settings | `REDMINE_SENSEI_AWS_*` |
| MCP client token | Encrypted setting | `REDMINE_SENSEI_MCP_TOKEN` |
| Qdrant API key | Encrypted setting | `REDMINE_SENSEI_QDRANT_API_KEY` |
| MCP OAuth client secret | Hash only, shown once | — |
| MCP OAuth access token | Hash only, 1-hour expiry | — |

Keys are never logged. Log lines are prefixed `redmine_sensei:`.

### 38.3 What leaves your instance

An analysis sends:

- the issue's subject, description, tracker, status, priority and assignee;
- the rule instruction and any system instructions;
- up to 100 reference labels;
- up to 5 recent comments (`max_prompt_journals`);
- attachment **names** (not contents);
- up to 5 other open issue subjects in the same project;
- up to 5 past decisions per kind, as field values only;
- optionally, up to 5 embedding neighbours.

Comments and neighbouring issues are filtered with `Journal.visible` /
`Issue.visible` for the **rule's author**, so private issues and private notes are
never sent.

It does **not** send: attachment contents beyond what is described below, users'
email addresses, time entries, other projects' data, or anything the rule's author
cannot see.

**What stays behind.** Nothing sent is stored, unless **Archive the prompt on every
run** is on. Then the exact message list is written to `sensei_runs.prompt_text`,
capped at 64 000 characters, shown collapsed on the runs screen, and deleted with
the run by `redmine_sensei:prune`. That column holds issue text verbatim, so treat a
database dump as carrying issue content — it always did for `sensei_proposals`, and
this setting makes it explicit for prompts too.

**Attachments.** Retrieval indexes the *text* of text-format attachments only, read
from disk during `redmine_sensei:index`; that text reaches the embedding endpoint,
not the chat endpoint. A binary attachment is never read.

### 38.4 Blast-radius controls

| Control | Bounds |
| --- | --- |
| `dry_run` | Any write at all |
| `max_pending_proposals` | Review queue growth per issue |
| Daily call / token limits | Cost |
| `scheduled_batch_limit` | Analyses per sweep |
| `max_tool_calls`, `tool_timeout` | Tool loop time and depth |
| Auto-apply subset | What can bypass review at all |

### 38.5 Reporting a vulnerability

Do **not** use the public tracker. Follow [SECURITY.md](SECURITY.md).

---

## 39. Operations runbook

### 39.1 Daily checks

| Check | Where | Expected |
| --- | --- | --- |
| Runs screen has today's activity | Runs screen | New `succeeded` rows |
| No pile-up of `running` | Runs screen | None older than the queue timeout |
| Pending queue is moving | Proposals screen | Count not monotonically rising |
| Budget not exhausted | Settings / runs | No budget `skipped` messages, or a deliberate cap |

### 39.2 The queue

| Topic | Detail |
| --- | --- |
| Job | `RedmineSensei::AnalyzeIssueJob` on the default queue |
| Requirement | A running ActiveJob worker — Redmine's default production setup provides one |
| Symptom of no worker | Runs stay `running`; nothing is proposed |
| Scheduled sweep | `redmine_sensei:triage` queues `ScheduledSweepJob`; cron it |

### 39.3 Backup and restore

| Item | Where | In a normal Redmine dump? |
| --- | --- | --- |
| Proposals, runs, audit entries | Plugin tables | Yes — same database |
| Rules, skills, MCP servers | Plugin tables | Yes |
| Index entries and vectors | Plugin tables (`sensei_index_entries`, `sensei_embeddings`), or mirrored to Qdrant | Yes for the tables; Qdrant is a rebuildable mirror |
| Chat history and usage counters | Plugin tables (`sensei_chats`, `sensei_chat_messages`, `sensei_usages`) | Yes |
| Settings, including encrypted keys | `settings` table row `plugin_redmine_sensei` | Yes |

A restored instance keeps working with the same key material only if the Rails
`secret_key_base` (used for encryption) is also the same. If you rotate
`secret_key_base`, re-enter stored secrets — environment variables are unaffected.

### 39.4 Retention and pruning

| What | Deleted by prune | Deleted at |
| --- | --- | --- |
| Runs older than `retention_days` | Yes | 90 days by default |
| Proposals never applied, older than `retention_days` | Yes | 90 days by default |
| Applied proposals and their audit entries | **No** | Never |
| Usage counters | No | — |

Run it nightly:

```cron
15 3 * * * cd /path/to/redmine && RAILS_ENV=production bin/bundle exec rake redmine_sensei:prune   # your Redmine home directory (or $REDMINE_HOME)
```

or press **Prune now** on the rules screen. `last_pruned_at` records the last run.

### 39.5 Monitoring

| Signal | Meaning | Action |
| --- | --- | --- |
| `failed` run rate rising | Provider outage, key expiry, model retirement | Check the error column |
| Token use per run rising | Longer prompts (more comments, neighbours, examples) | Trim settings |
| Skip reason "pending limit" frequent | Review queue is the bottleneck | Review, or raise the limit |
| Rejection reason "hallucinated" rising | Instruction or model too weak | Rewrite the instruction, try a stronger model |
| `running` rows stuck | Worker down | Restart the worker |
| No rows at all for a day | cron missing, plugin disabled, or module off | Check in that order |

### 39.6 Scaling and design limits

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
| Provider timeout | 60 s | `request_timeout` |
| Retries per call | 1 | 429/5xx only |
| Tool round trips per analysis | 4 | `max_tool_calls` |

One job per issue event, not per rule, so ten rules still enqueue one job. Proposal
listing is paginated, and the plugin adds only the indexes it needs —
`sensei_proposals(issue_id, status)`, `sensei_runs(created_at)`.

### 39.7 Translations

```sh
RAILS_ENV=production bin/bundle exec rake redmine_sensei:locales LOCALE=de VERBOSE=1
```

The task reports the keys a locale still misses. English is the only shipped
locale; the UI is fully translatable.

---

## 40. Troubleshooting

### 40.1 Symptom table

| Symptom | Check | Fix |
| --- | --- | --- |
| Nothing happens when I save an issue | Yellow banner on the rules screen; module enabled; rule enabled; trigger matches | Enable Sensei and configure the endpoint/model |
| A run says `skipped` | The message column | It names the cause: pending limit, duplicate, budget, or policy |
| A run says `failed` | The error column | Provider unreachable, wrong key, wrong model name, or timeout |
| Proposals exist but the issue block is empty | Project permission, module enabled | Grant **View Sensei proposals**, enable the module |
| Proposal has fewer fields than expected | The **Decisions** column on the run | Fields not on the whitelist are dropped by design; widen the rule |
| Apply refuses | Message under the proposal | Issue changed (stale), you cannot edit the field, workflow forbids it, or dry run is on |
| Apply fails naming fields | Your role or the workflow | Grant edit rights, or move the issue to a step that allows the change |
| Model list empty | Endpoint, key, and whether the provider implements `/models` | Some providers do not; type the model name |
| Sweep proposes nothing | `stale_days` and `cooldown_days`, and the last run per rule | A cooldown suppresses issues that were already proposed |
| Ask panel 403 | Mode, permission | AI-first mode plus **Use Sensei chat** |
| Search returns nothing | Index built? | `redmine_sensei:index PROJECT=…` |
| Embeddings fail | Protocol | Native Anthropic has no embeddings endpoint |
| Runs stuck `running` | Worker | Start or restart the ActiveJob worker |
| Screens look unstyled / icons missing | Plugin assets | `rake assets:precompile`, then restart the application |
| Secrets rejected after a restore | `secret_key_base` changed | Re-enter stored secrets, or move them to environment variables |
| MCP server shows no tools | **Test connection** | The honest answer: that is what the server serves |

### 40.2 Where the logs are

Rails production log, lines prefixed with the plugin name. The runs screen usually
answers faster than the log: every skip and failure has a stored reason.

### 40.3 A diagnostic order that works

1. Runs screen: is there a run for the trigger at all?
2. If `skipped`: read the message — it is the whole answer.
3. If `failed`: read the error — provider, key, model, timeout.
4. If `succeeded` but no proposal: read the decisions — policy dropped everything.
5. If a proposal exists but the issue shows nothing: permission or module.
6. If apply fails: the message names stale, field or workflow.

---

## 41. FAQ

**Does the model ever write to an issue?**
No. `RedmineSensei::Applier` writes, only on approval, as the approver.

**Can a rule widen its own scope?**
No. The whitelist is applied after the model answers; a skill or tool cannot
change it.

**Can I use it without sending data to a cloud provider?**
Yes, if you run an OpenAI-compatible endpoint yourself (Ollama, vLLM, LiteLLM).
The plugin adds no gems and needs no external service beyond the provider and,
optionally, Qdrant.

**Which model should I start with?**
A cheap, fast model for a classification rule, and a capable one for text rules.
Set **Fast model** so classification does not use the expensive one.

**Do I have to review every change?**
Only if you leave auto-apply off. Auto-apply is restricted to description,
priority and assignee, and can be gated by a confidence floor.

**What happens if two people approve at once?**
The second apply is refused: only a pending proposal applies. The first writes and
records the audit entry.

**What happens if someone edits the issue after the proposal was made?**
The apply is refused and the proposal becomes `stale`. Nothing is written.

**Can I undo an automated change?**
Yes — revert on an applied proposal, while the issue still matches what Sensei
wrote.

**Does prune delete my audit trail?**
No. Applied proposals and their audit entries are kept; prune removes diagnostics
and never-applied proposals.

**Can different projects use different providers?**
No. One provider configuration for the whole instance; rules, budgets and skills
are per project.

**How much does it cost?**
One provider call per analysis (two with second-pass review, one per field group
with multi-agent), plus embeddings when retrieval is on. Budgets cap both.

**Is my data used to train the model?**
That is between you and your provider. The plugin only sends the fields listed in
[§38.3](#383-what-leaves-your-instance) and stores nothing outside your database.

**Can I run it air-gapped?**
Yes, against a local OpenAI-compatible endpoint. Retrieval and Qdrant need no
internet either; only the provider host must be reachable (it can be localhost).

**Why is my category proposal refused?**
Category ids are validated against the issue's own project; a category from another
project is refused rather than written.

**Why did the model propose nothing?**
The instruction may not match, the issue may already satisfy it, or the policy
dropped everything. Read the run's decisions column.

**Can I see what was sent to the provider?**
Not verbatim — the plugin does not store prompts. What it sends is enumerated in
[§38.3](#383-what-leaves-your-instance) and bounded by settings you control.

**Does it work with Redmine 6.1?**
It is declared for 6.0+ and CI targets 6.1-stable; local verification is on 7.0.3.
See [§4](#4-requirements-and-compatibility).

---

## 42. Known limitations

- Issues only for proposals. Wikis, projects and time entries are not analysed —
  except a project-target rule, which proposes project name, description and
  project custom fields with mandatory review.
- Issue custom fields only: project, user and time-entry custom fields are not
  addressable.
- One provider configuration for the whole instance.
- Budgets are per plugin or per rule; there is no per-project budget.
- No in-process scheduler: the scheduled sweep needs cron or the **Run sweep**
  button.
- English is the only shipped locale (the UI is fully translatable).
- No GraphQL layer: Redmine has no GraphQL API.
- Uninstalling drops the audit trail with the tables — export first.
- Titan tool calling on Bedrock remains prompt-envelope emulation, because AWS
  offers no tool use for Titan Text; Llama and Mistral use the native Converse
  contract ([§8.5](#85-tool-calling-on-bedrock-native-converse-and-one-fallback)).
- Native Anthropic has no embeddings endpoint, so retrieval and semantic context
  are unavailable on that protocol.
- Prompts are not stored; only field-level decisions and token counts are.

---

## 43. Support, versioning and releases

### 43.1 Support

- Bugs and feature requests: [issues](https://github.com/Arean82/redmine_sensei/issues).
- Before reporting, check the runs page and `redmine_sensei:stats`; most "nothing
  happened" cases are a disabled rule, a missing module, an idle worker or a spent
  budget, and each of those is visible there.
- Security problems: **not** the public tracker — follow [SECURITY.md](SECURITY.md).

### 43.2 Versioning

Semantic versioning: **major** for a migration or a break in the REST API or stored
data, **minor** for backwards-compatible features, **patch** for fixes.
`RedmineSensei::VERSION` in `lib/redmine_sensei.rb` is the single source of truth —
`init.rb` passes it to `Redmine::Plugin.register`, so the version in
*Administration → Plugins* is always that one. Every release bumps the constant, adds
a `CHANGELOG.md` section, updates the version line in the README, and is tagged
`vX.Y.Z` with the changelog heading as the message.

### 43.3 Release checklist for administrators

| Step | Command or screen |
| --- | --- |
| Read the changelog section for the release | `CHANGELOG.md` |
| Back up the database | Your normal Redmine backup |
| Install the new tree | Replace `plugins/redmine_sensei` |
| Migrate | `rake redmine:plugins:migrate NAME=redmine_sensei` |
| Precompile assets if the release changed them | `rake assets:precompile` |
| Restart application **and** worker | Your service manager |
| Verify | [§5.3](#53-verify) |

---

## Appendix A. Glossary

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
| Mode | Default (automation only) or AI-first (also the Ask panel, search, completion and reports) |
| Skill | A named capability: an instruction, the read-only tools it may use, and examples |
| Tool | One read-only function the model may ask for during an analysis, e.g. `search_issues` |
| Index entry | One embedded record (issue, comment or wiki page) used by search and the Ask panel |
| Protocol | A wire format: OpenAI-compatible, Anthropic, Gemini, Cohere, Vertex AI, Bedrock, or a registered one |
| Family | A model series inside a protocol, e.g. the five Bedrock families |
| Envelope | The `{"tool": …, "arguments": …}` reply shape used to emulate tool calls where no `tools` field exists |
| Vector store | Where embeddings live and are compared: the internal table or Qdrant |
| MCP | Model Context Protocol; Sensei can serve it (`/sensei_mcp`) and consume it (MCP servers) |
| DCR | Dynamic Client Registration, the OAuth2 flow the MCP endpoint offers |
| Confidence floor | The minimum model confidence below which auto-apply is refused |
| Second pass | A self-critique call that drops changes the model no longer defends |
| Multi-agent | Splitting a rule's fields between worker calls and merging the answers |

---

## Appendix B. Demo data for screenshots

`script/sensei_demo_data.rb` creates a disposable sample — project `sensei-demo`,
three issues, one rule, one pending proposal, three runs and two external MCP
servers — so screenshots and manual walkthroughs show real rows instead of empty
tables. Everything it creates carries the same `sensei-demo` token. Both MCP
servers are disabled, so nothing is contacted.

```sh
bin/rails runner plugins/redmine_sensei/script/sensei_demo_data.rb add
bin/rails runner plugins/redmine_sensei/script/sensei_demo_data.rb remove
```

`add` calls the removal first, so running it twice leaves one copy. `remove` deletes
exactly what the seeding created, including the demo role it adds for the screenshot
account. It never touches usage counters, the audit rows of real proposals, the
plugin settings, or any other project. Use `RAILS_ENV=production` when photographing a production-mode
instance.

Screenshots in this manual come from that data:

| Image | Shows |
| --- | --- |
| `images/proposal-review.png` | The proposals queue with a pending proposal |
| `images/runs.png` | The runs screen with succeeded, skipped and failed rows |
| `images/ask-panel.png` | The Ask panel with a cited answer |
| `images/project-health.png` | The project health report |

---

## Appendix C. Revision history of this manual

| Edition | Plugin version | Change |
| --- | --- | --- |
| Enterprise edition, rev 2 | 1.6.0 | Restructured into six parts; added requirements, installation, upgrade/uninstall, provider and protocol chapter, complete settings reference including settings without a form field, model routing, auto-apply and confidence floor, multi-agent analysis, embeddings and vector stores, MCP client and MCP OAuth2, security and data handling, operations runbook, FAQ, limitations, support and revision history |
| rev 1 | 1.5.0 | First manual: concepts, rules, proposals, review, runs, budgets, permissions, API and MCP, command line, troubleshooting, glossary |

---

*End of manual.*
