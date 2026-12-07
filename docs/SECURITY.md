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

## Credentials

The provider API key can live in the settings table or in the
`REDMINE_SENSEI_API_KEY` environment variable, which takes precedence. Prefer the
environment variable: Redmine stores settings in the database and includes them
in backups and database dumps.

The key is never written to logs. Provider errors are recorded with at most 200
characters of the response body, which is the provider's error text for 4xx/5xx
responses.

## Permissions

| Permission | Scope | Grants |
| --- | --- | --- |
| `view_sensei_proposals` | Project | See proposals on the issue page and list |
| `review_sensei_proposals` | Project | Approve, reject, revert |
| `run_sensei_analysis` | Project | Trigger analysis manually |
| Rule management | Global | Administrators only |

The cross-project proposal list is administrator-only because the permission
model has no global equivalent. A proposal for a project you are not a member of
is not visible to you.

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

If none of this is acceptable for a project, do not enable the Sensei module
there, or point the endpoint at a self-hosted model.

## MCP surface

The MCP endpoint is off by default (`mcp_enabled`). When on it requires an
authenticated, non-anonymous API key, exposes four tools, and enforces the same
project permissions as the UI for every call. Approve and reject additionally
require `review_sensei_proposals`, and the dry-run guard still applies because
both paths go through the same services.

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

There are daily call and token budgets (`RedmineSensei::Budget`), plugin-wide and
per rule, counted from `sensei_runs`. They are allowances per plugin or per rule,
not per project or per user, so a per-project ceiling still belongs to the
provider account.

## Reporting a vulnerability

Open a private report through the repository's security advisory page rather
than a public issue. Include the version, the configuration, and a reproduction.
