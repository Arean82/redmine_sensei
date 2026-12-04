# REST API

All endpoints are JSON, require Redmine's REST API to be enabled
(**Administration → Settings → API**), and accept either header:

```
X-Redmine-API-Key: <user api key>
```

or the `key` query parameter. The user behind the key needs the same permissions
as in the web interface: `view_sensei_proposals`, `review_sensei_proposals` and
`run_sensei_analysis`, granted through a role on a project with the **Sensei**
module enabled.

Errors follow Redmine's shape and stop at the first problem:

```json
{ "errors": ["issue changed since the proposal was proposed: priority_id"] }
```

| Status | Meaning |
| --- | --- |
| 200 | Success |
| 201 | Analysis ran |
| 401 | Missing or invalid API key |
| 403 | The user may not do this here |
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

Optional `note` is stored in the audit entry. Only a `pending` proposal can be
rejected; otherwise `422`.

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
