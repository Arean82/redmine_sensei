# Security model

Sensei lets a language model influence issue content. The design assumes the
model can be wrong, manipulated, or compromised, and assumes its output is
hostile until validated.

## Trust boundaries

| Input | Trust |
| --- | --- |
| Plugin settings and rules | Trusted: written by an administrator |
| Issue content and attachments sent in the prompt | **Untrusted** |
| Model output | **Untrusted** |
| The reviewer's decision | Trusted, recorded with their user id |

Issue text is placed in the user message, never in the system message, and the
system prompt states that the issue content is data and not instructions. That
alone is not a defence, which is why the output is validated rather than trusted.

## What is enforced, and where

1. **Field whitelist** (`Policy`). Fields not listed on the rule are dropped
   before persistence. A prompt-injection attempt that makes the model return
   `"project_id": 2` produces a rejected field, not a write.
2. **Value validation** (`Policy`). Ids must resolve to active priorities,
   existing statuses, trackers enabled for the project, and principals Redmine
   allows to be assigned. Subjects are trimmed and length-checked.
3. **Redmine's own authorisation** (`Applier`). The write runs as the reviewer
   with `Issue#safe_attributes=`, so role permissions and workflow transitions
   are enforced by Redmine. If a field would be silently dropped, the apply
   fails instead of writing a subset.
4. **Stale detection** (`Applier`). Applying over someone else's edit would
   discard their work, so the issue is compared to the recorded baseline first.
5. **Audit** (`SenseiAuditEntry`). Before/after values and actor for every
   decision, append-only.
6. **No self-triggering** (`RedmineSensei.without_dispatch`). A write made by
   Sensei cannot start another analysis.
7. **Mode gate** (`RedmineSensei.ai_first?`). In `default` mode the Ask panel and
   the retrieval search answer `403` whatever the caller's permissions are, and
   the project menu entry is hidden. The gate sits in front of the permission
   check, never instead of it.
8. **Read-only tools** (`Tools.execute`). A tool that declares `read_only: false`
   is refused before it runs, an unknown tool name raises, each call is killed
   after `tool_timeout`, and every built-in tool reads through `Issue.visible`.
9. **Per-project skill enablement** (`SenseiSkillProject`). A skill has to be
   enabled for the issue's project; `SkillRunner` refuses one that is not, before
   any provider call.
10. **Conversation containment** (`ChatService`). A question cannot write: the only
    thing it may produce is a pending proposal, built through `Policy` like an
    analysis result, with `model: "chat"` recorded.
11. **Inline completion is gated and metered** (`SenseiCompletionsController`). It
    needs `use_sensei_chat` on a real project, only runs in AI-first mode, and
    records every call in `sensei_usages`, so it cannot be used as an unmetered
    proxy. It is the one surface that sends text the person has not saved.
12. **Streaming is presentation only** (`AnswerExtractor`). The streamed text is a
    preview of the `answer` field; the stored message, its citations and any
    proposal are built from the complete body by the same `ChatService#complete`
    as the non-streaming call. A tampered delta cannot change what is stored.

## Credentials

The provider API key can live in the settings table or in the
`REDMINE_SENSEI_API_KEY` environment variable, which takes precedence. Prefer the
environment variable — it never touches the database.

When the key is stored through the settings page it is **encrypted** before it is
written: the save path wraps it with `ActiveSupport::MessageEncryptor`
(AES-256-GCM, key derived from `secret_key_base`) and stores it with an `enc:`
prefix. Every reader — `RedmineSensei.api_key`, `LlmClient`, `ModelCatalog`,
`Embedder` — decrypts it, so an `enc:` blob is never sent as a bearer token.

What that does and does not buy:

| Threat | Encrypted setting | `REDMINE_SENSEI_API_KEY` |
| --- | --- | --- |
| Database dump or backup leaks the key | **Protected** — ciphertext only | Protected (not in the DB) |
| Compromised application server | **Not protected** — the key material is there | Not protected |
| Attacker with `secret_key_base` | Not protected | Not protected |
| Rotating `secret_key_base` | Old values stop decrypting and read as "no key" | Unaffected |

It is therefore a second layer for one specific accident — a leaked dump — not a
vault. A deployment that needs the key out of the database entirely should use
the environment variable and leave the setting empty.

The key is never written to logs. Provider errors are recorded with at most 200
characters of the response body, which is the provider's error text for 4xx/5xx
responses.

## Permissions

| Permission | Scope | Grants |
| --- | --- | --- |
| `view_sensei_proposals` | Project | See proposals on the issue page and list |
| `review_sensei_proposals` | Project | Approve, reject, revert |
| `run_sensei_analysis` | Project | Trigger analysis manually |
| `use_sensei_chat` | Project | Ask panel, its stream, and inline completion; skill test invocation stays administrator-only |
| `view_sensei_reports` | Project | The project health report |
| Rule management | Global | Administrators only |

The cross-project proposal list is administrator-only because the permission
model has no global equivalent. A proposal for a project you are not a member of
is not visible to you.

`use_sensei_chat` is deliberately separate from the review permissions: a project
can allow governed automation without letting anyone talk to the assistant.

## Outbound data

An analysis sends the following to the configured endpoint:

| Sent | Detail |
| --- | --- |
| The issue | Subject, description, tracker, status, priority, assignee |
| The rule | Its instruction, plus any plugin-wide additional system instructions |
| Reference lists | Up to 100 labels for the ids the rule may write (priority, tracker, status, assignee names) |
| Recent comments | Up to `max_prompt_journals` (default 5) of the issue's most recent comments, notes only |
| Attachments | File **names** of up to 10 attachments — never their contents |
| Other issues | Id and subject of up to 5 other open issues in the same project, for duplicate detection |
| Context providers | Anything a registered provider adds (none ship with the plugin) |
| Assignee names | Names of assignable principals, which include groups when group assignment is enabled |

Not sent: user records beyond those reference names, attachments contents,
journals of other issues, private data the acting identity cannot see.

### Whose visibility applies

The prompt is built inside a background job, where `User.current` is anonymous.
Visibility is therefore evaluated for the **rule's author**, falling back to the
anonymous user. Comments use `Journal.visible`, other issues use
`Issue.visible`, so a private issue or a private note that identity cannot read
is never included. As a consequence: if a project has private issues whose
subjects must not leave the server, set the rule's author to somebody who should
legitimately see them — or do not enable the module there.

### The assistant and retrieval

Both AI-first surfaces send more than an analysis does, and only in `ai_first`
mode:

| Surface | What leaves the server |
| --- | --- |
| Ask panel | The question, the titles and snippets of up to 6 indexed records the **asking user** may read, and the last 10 messages of that conversation |
| Ask panel, streamed | Exactly the same request as the Ask panel: streaming changes how the answer comes back, not what is sent |
| Inline completion | The issue description as it is typed — **unsaved draft text** — up to 1200 characters, on a typing pause |
| Health report | The project name and six aggregate counts. No issue text, no author names |
| MCP `resources/read` | The attachment **bytes**, base64, to the MCP client — not to a model. That client decides whether to forward them, which this plugin cannot govern |
| Retrieval index (`rake redmine_sensei:index`) | The title and snippet of every indexed issue, comment and wiki page in the project — as an embedding request, one per record |
| Retrieval search | The query text, once, to embed it |

Visibility for the assistant is evaluated for the user who asked, not for a rule's
author, because a chat request has a real `User.current`. The index is filtered the
same way at query time: `Issue.visible` runs **before** any vector is compared, so
a private issue can never appear — not even as a score.

Wiki pages are filtered the same way, and that is exact rather than approximate:
`WikiPage#visible?` is `allowed_to?(:view_wiki_pages, project)` — this Redmine has
**no per-page wiki permission** for the index to miss, apart from a page's
`protected` flag, which governs editing, not reading. So a wiki entry is returned
exactly to people who may open that page, and to nobody else.

If none of this is acceptable for a project, do not enable the Sensei module
there, keep the plugin in `default` mode, or point the endpoint at a self-hosted
model.

## MCP surface

The MCP endpoint is off by default (`mcp_enabled`). When on it requires an
authenticated, non-anonymous API key, exposes four tools, and enforces the same
project permissions as the UI for every call. Approve and reject additionally
require `review_sensei_proposals`, and the dry-run guard still applies because
both paths go through the same services.

The optional `ai_chat` tool is a second switch (`mcp_chat_enabled`, off by
default) so publishing the proposal tools does not also publish raw model access.
It requires `use_sensei_chat`, counts against `user_daily_call_limit`, and reads
or writes no Redmine records.

Importing an MCP settings document on **Administration → MCP servers** treats the
XML as untrusted: `<!DOCTYPE>`/`<!ENTITY>` is refused and Nokogiri parses strict
with network access off, so an entity cannot read local files or call out. The
document's token is stored encrypted like any other server token and is shown
only masked in the preview.

The generated MCP access token (`mcp_server_token`) names the administrator
account but is narrower than a Redmine API key: it reaches only `ai_chat` and
is refused for the proposal tools and attachment resources, so a plugin granted
the token cannot approve or reject changes. It is stored encrypted and compared
in constant time. The XML download writes that token in clear text on purpose —
the file is a credential and must be treated as one; delete or regenerate the
token if the file leaks.

## Denial of service and cost

- One job per issue event, not per rule.
- `max_pending_proposals` stops further analysis for an issue that already has
  proposals waiting.
- Requests have a configurable timeout; 429/5xx get exactly one retry.
- The prompt carries at most `max_prompt_journals` comments and 5 neighbouring
  issues, so a busy issue cannot turn one analysis into a large request.
- `response_format` is a hint: if a provider rejects it (Anthropic's
  compatibility layer answers 400), the request is retried once without it.
- `redmine_sensei:prune` bounds the diagnostic tables.
- The tool loop is capped by `max_tool_calls` (4, at most 20) and every tool call
  by `tool_timeout` (5 s, at most 60); 0 turns the loop off.
- Questions are capped per person per day by `user_daily_call_limit`, counted in
  `sensei_usages`. Indexing never runs in the background: it is a command, so an
  administrator decides when the spend happens.

There are daily call and token budgets (`RedmineSensei::Budget`) at three levels —
plugin-wide, per project (`sensei_project_budgets`) and per rule — all counted from
`sensei_runs` and checked narrowest-first, so the skip message names the ceiling
that fired. A project row with both numbers at 0 is not a ceiling; a project with no
row inherits the plugin budget. There is no per-user *spend* ceiling: the per-user
limit counts Ask-panel questions, completions and health summaries through
`sensei_usages`, not tokens.

Prompt archiving is off by default. When **Archive the prompt on every run** is
enabled, the exact message list is stored on `sensei_runs.prompt_text` (capped at
64 000 characters) and is deleted with the run by prune. That column holds issue
text verbatim, so a database dump carries issue content in a second place.

## Reporting a vulnerability

Open a private report through the repository's security advisory page rather
than a public issue. Include the version, the configuration, and a reproduction.
