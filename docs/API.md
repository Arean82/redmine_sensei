# REST API

All endpoints are JSON, require Redmine's REST API to be enabled
(**Administration → Settings → API**), and accept either header:

```
X-Redmine-API-Key: <user api key>
```

or the `key` query parameter. The user behind the key needs the same permissions
as in the web interface, granted through a role on a project with the **Sensei**
module enabled:

| Permission | Endpoints |
| --- | --- |
| `view_sensei_proposals` | `GET /sensei_proposals(/…).json`, `GET /projects/:project_id/sensei_search.json` |
| `review_sensei_proposals` | `approve`, `reject`, `revert`, `bulk`, MCP approve/reject |
| `run_sensei_analysis` | `POST /projects/:project_id/sensei/analyze/:issue_id.json` |
| `use_sensei_chat` | `GET`/`POST /projects/:project_id/sensei_chat.json`, `POST …/sensei_chat/stream`, `POST /sensei_completions` |
| `view_sensei_reports` | `GET /projects/:project_id/sensei_report` |

Two endpoints additionally require **AI-first mode** and answer `403` in `default`
mode whatever the key's permissions are: the retrieval search and the Ask panel.
Administrators get the model list and the MCP endpoint; the skills and rules
screens have no JSON API.

Errors follow Redmine's shape and stop at the first problem:

```json
{ "errors": ["issue changed since the proposal was proposed: priority_id"] }
```

| Status | Meaning |
| --- | --- |
| 200 | Success |
| 201 | Analysis ran |
| 401 | Missing or invalid API key |
| 403 | The user may not do this here, dry run is enabled, or an AI-first endpoint was called in `default` mode |
| 404 | No such proposal, project or issue |
| 409 | The issue changed since the proposal was made |
| 422 | The write was refused (permission, workflow, validation) |

## List proposals

```
GET /sensei_proposals.json?status=pending
```

`status` is one of `pending`, `applied`, `rejected`, `reverted`, `stale` or
`all`. Without a `project_id` the list is cross-project and admin-only; with
`/projects/:project_id/sensei_proposals.json` it is scoped to that project and
needs `view_sensei_proposals` there.

```json
[
  {
    "id": 12,
    "issue_id": 42,
    "project_id": 3,
    "target_type": "issue",
    "status": "pending",
    "changes": { "priority_id": 5, "assigned_to_id": 7 },
    "rationale": "Customer reports a production outage.",
    "rule": "Triage created issues",
    "created_at": "2026-12-04T11:20:31.000Z",
    "applied_on": null,
    "reverted_on": null
  }
]
```

## Show a proposal

```
GET /sensei_proposals/12.json
```

Same object plus an `audit` array:

```json
{
  "audit": [
    { "action": "proposed", "user_id": null, "details": { "skipped": {}, "errors": [] },
      "created_at": "2026-12-04T11:20:31.000Z" }
  ]
}
```

## Approve

```
POST /sensei_proposals/12.json/approve
```

Applies the stored changes as the API user. Optional `note` is written into the
issue journal.

- `200` with the applied proposal;
- `409` if the issue changed since the proposal was made (the proposal becomes
  `stale`);
- `422` if the user may not edit the issue or Redmine refuses a field.

## Reject

```
POST /sensei_proposals/12.json/reject
```

Optional `reason` (one of `wrong_value`, `bad_wording`, `hallucinated`,
`not_needed`, `other`) and optional `note`, both stored on the proposal and in the
audit entry, and the reason returned as `rejection_reason` in the JSON payload.
Only a `pending` proposal can be rejected; otherwise `422`. An unknown reason is
refused with `422`.

## Bulk approve or reject

```
POST /sensei_proposals/bulk.json
{ "ids": [12, 13], "operation": "approve" }
```

For `operation: "reject"`, the same `reason` and `note` parameters apply to every
selected proposal.

`operation` is `approve` or `reject`. Each proposal is authorised and applied on
its own; a failure does not abort the batch.

```json
{
  "operation": "approve",
  "done": [12],
  "failed": [{ "id": 13, "error": "issue changed since the proposal was proposed: priority_id" }]
}
```

`200` when at least one succeeded, `422` when every item failed or nothing was
selected.

## Revert

```
POST /sensei_proposals/12.json/revert
```

Restores the values recorded before the proposal was applied. Only an `applied`
proposal can be reverted, and only while the issue still matches what Sensei
wrote — otherwise `409` and the proposal is left as it is. `200` with the
reverted proposal on success.

## List the provider's models

```
GET /sensei_models.json
```

Administrator only. Asks the configured provider for its model list and returns
it; the result is cached for an hour. `422` when no endpoint is configured, `502`
when the provider fails or does not implement `/models`.

```json
{ "models": ["model-a", "model-b"] }
```

## Proposal payload additions

`GET /sensei_proposals/:id.json` includes `target_type` (`issue` or `project`),
the `changes` map, `confidence`
(field name to percentage), `min_confidence`, and `rejection_reason` — one of the five codes after a rejection, `null` otherwise,
so a client can always read the key. The HTML page also shows the value recorded
before the proposal was made; the JSON payload does not expose that baseline.

## Search the retrieval index

```
GET /projects/:project_id/sensei_search.json?q=recipe+broken&limit=10
```

AI-first only; needs `view_sensei_proposals` on the project. `q` shorter than two
characters, or an installation without an embedding model, returns an empty
result set rather than an error. `limit` defaults to 10 and is capped at 50.

```json
{
  "query": "recipe broken",
  "results": [
    { "kind": "issue", "record_id": 42, "issue_id": 42,
      "title": "Cannot print recipe", "snippet": "printing is broken", "score": 0.8712 }
  ]
}
```

`kind` is `issue`, `comment` or `wiki`. `issue_id` is present for issues and
comments and `null` for wiki pages. `score` is cosine similarity; results are
ordered by it. Every result is a record the key's user may read — visibility is
applied before the vectors are compared, so a private issue never appears, not
even as a score.

## Ask panel

```
GET  /projects/:project_id/sensei_chat.json
POST /projects/:project_id/sensei_chat.json?question=why+is+%231+blocked
```

AI-first only; needs `use_sensei_chat` on the project. `GET` returns the
conversation of the key's user, newest last:

```json
{ "messages": [
    { "id": 7, "role": "user", "content": "why is #1 blocked", "citations": [],
      "proposal_id": null, "created_at": "2026-12-07T09:12:02.000Z" },
    { "id": 8, "role": "assistant", "content": "Issue #1 is blocked by #4.",
      "citations": [ { "kind": "issue", "record_id": 1, "issue_id": 1,
                       "title": "Login fails", "score": 0.83 } ],
      "proposal_id": null, "created_at": "2026-12-07T09:12:09.000Z" } ] }
```

`POST` asks a question and returns the answer. The question is also stored as a
message, so the next `GET` shows it.

```json
{ "answer": "Issue #1 is blocked by #4. Raise its priority.",
  "citations": [ { "kind": "issue", "record_id": 1, "issue_id": 1,
                   "title": "Login fails", "score": 0.83 } ],
  "proposal_id": 31 }
```

- `200` with the answer; `proposal_id` is `null` when the model suggested
  nothing, and otherwise the id of a **pending** proposal the caller still has to
  have reviewed.
- `422` when the question is blank, the provider is not configured, or the
  per-user daily question limit is reached (`error` carries the reason).
- `403` in `default` mode, or without `use_sensei_chat`.

Nothing in this endpoint writes to an issue. A suggested change goes through
`Policy` against an enabled rule of the project, exactly like an analysis result,
and lands in the review queue with `model: "chat"`.

## Stream an answer

```
POST /projects/:project_id/sensei_chat/stream?question=why+is+%231+blocked
Accept: text/event-stream
```

AI-first only; needs `use_sensei_chat` on the project. Same permission and mode
gates as the Ask panel, and the same side effects: the question and the answer are
stored, and a suggested change becomes a pending proposal.

The response is `text/event-stream`, and the status line is sent before the
provider can fail, so failures arrive as an event rather than as a status code.
`X-Accel-Buffering: no` is set so nginx does not hold the body back.

| Event | Data | When |
| --- | --- | --- |
| `delta` | `{"delta": "Because #1 is "}` | Once per piece of answer text, as it arrives |
| `error` | `{"error": "daily question limit reached"}` | Instead of `done`; nothing was stored |
| `done` | `{"answer": "…", "citations": [...], "proposal_id": 31}` | Once, last |

```
event: delta
data: {"delta":"Issue #1 is "}

event: delta
data: {"delta":"blocked by #4."}

event: done
data: {"answer":"Issue #1 is blocked by #4.","citations":[],"proposal_id":null}
```

Only the text of the `answer` field is streamed: the raw reply is a JSON object,
and sending it verbatim would show the caller JSON scaffolding. The body that
arrives by the end of the stream is the same object the non-streaming `POST`
returns, so a client that ignores `delta` and reads only `done` behaves exactly
like a client of the plain endpoint.

`403` in `default` mode or without `use_sensei_chat`, and those are sent before any
event. A streamed reply carries no token usage, so the call is counted in the
per-user quota and its tokens are not.

## Project health report

```
GET /projects/:project_id/sensei_report?days=30
```

AI-first only; needs `view_sensei_reports` on the project. `days` defaults to 7
and is clamped to 1–90. The numbers are plain aggregates over the project's own
issues, time entries and comments; only `summary` can be written by the model,
and it falls back to a fixed sentence when no provider is configured or the
caller is over the daily limit.

```json
{
  "metrics": {
    "days": 30,
    "open_issues": 12,
    "overdue_issues": 3,
    "stale_issues": 5,
    "hours_logged": 41.5,
    "comments_count": 27
  },
  "summary": "- Two releases are at risk\n- Three issues are past due"
}
```

`403` in `default` mode or without the permission.

## Inline completion

```
POST /sensei_completions
project_id=my-project&text=<the text so far>
```

AI-first only; needs `use_sensei_chat` on the project named by `project_id`.
Returns at most one or two sentences of continuation:

```json
{ "completion": " and the tray sensor reports a jam." }
```

Every failure — no provider, over the daily limit, provider error, a project the
caller cannot use — answers `200` with `{"completion": ""}`, because a red error
under a text area is worse than no suggestion. A `403` is returned only for a
missing project, a missing permission or `default` mode, which are the cases the
browser should not paper over.

The prefix is capped at 1200 characters and a shorter prefix than 15 characters
never reaches the provider. Each call is recorded in `sensei_usages`, so
`user_daily_call_limit` covers inline completion as well as questions.

## MCP endpoint

A JSON-RPC 2.0 endpoint for MCP clients, disabled unless enabled in the plugin
settings. Authentication is a Redmine API key **or** an OAuth2 bearer token;
every tool is bound by project permissions either way.

```
POST /sensei_mcp
X-Redmine-API-Key: <key>
{ "jsonrpc": "2.0", "id": 1, "method": "tools/call",
  "params": { "name": "list_proposals", "arguments": { "status": "pending" } } }
```

### OAuth2

Dynamic client registration (RFC 7591) and the client-credentials grant:

```
POST /sensei_mcp/register      {"client_name": "my-agent"}
  → 201 {"client_id": "...", "client_secret": "...", "grant_types": ["client_credentials"]}

POST /sensei_mcp/token         grant_type=client_credentials&client_id=...&client_secret=...
  → 200 {"access_token": "...", "token_type": "Bearer", "expires_in": 3600}
```

The secret is returned once and stored only as a SHA-256 hash; the access token is
stored hashed too and expires after an hour, so a leaked token stops working on
its own. Send it as `Authorization: Bearer <token>` on `POST /sensei_mcp`.

### instructions

`initialize` returns an `instructions` field read from the plugin settings on
every call, so an administrator's edit reaches the next client without a restart.

Methods: `initialize`, `ping`, `tools/list`, `tools/call`, `resources/list`,
`resources/read`. Tools: `list_proposals`, `get_proposal`, `approve_proposal`,
`reject_proposal`. A tool result carries JSON in `result.content[0].text`;
failures come back as a JSON-RPC error with `-32000` (refused) or `-32602`
(unknown tool or bad parameter).

### Resources: issue attachments

`initialize` advertises `capabilities.resources`, so a client can discover the
attachment surface.

```
POST /sensei_mcp
{ "jsonrpc": "2.0", "id": 1, "method": "resources/list" }
```

Returns metadata only — never the bytes — for attachments of issues the caller
may read, newest table order, at most 100 entries:

```json
{ "resources": [
    { "uri": "sensei://issues/42/attachments/7",
      "name": "error.log",
      "description": "2048 bytes",
      "mimeType": "text/plain" } ] }
```

Visibility is `Issue.visible(caller)`, so a private issue's attachment neither
appears in the list nor resolves through `resources/read`. The listing never
exposes a filename the caller could not already open in Redmine.

```
{ "jsonrpc": "2.0", "id": 2, "method": "resources/read",
  "params": { "uri": "sensei://issues/42/attachments/7" } }
```

```json
{ "contents": [ { "uri": "sensei://issues/42/attachments/7",
                  "mimeType": "text/plain", "blob": "<base64>" } ] }
```

The URI shape is fixed: `sensei://issues/<issue_id>/attachments/<attachment_id>`,
both ids numeric. Anything else is `-32602 Invalid resource URI`. An attachment
larger than **5 MiB** is refused with `-32602` rather than base64'd into memory,
and a row whose file is missing on disk is also `-32602`
(`Attachment file is unavailable`) instead of a `-32603` internal error.

Once the bytes reach an MCP client, that client decides what to do with them —
including whether to send them to a model. That is outside what this plugin can
govern, and it is why the file cap and the visibility check happen here.

## Trigger an analysis

```
POST /projects/3/sensei/analyze/42.json
```

Runs every enabled rule for the project against issue 42 **synchronously** and
returns the proposals it created:

```json
{ "proposals_created": 1, "ids": [13] }
```

`201` on success, `422` when Sensei is disabled or no rule applies.

`curl` example:

```sh
curl -s -X POST \
  -H "X-Redmine-API-Key: $REDMINE_KEY" \
  -H "Content-Type: application/json" \
  "https://redmine.example.com/projects/3/sensei/analyze/42.json"
```
