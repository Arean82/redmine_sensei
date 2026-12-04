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

An analysis sends the issue subject, description, tracker, status, priority,
assignee, the rule instruction, and up to 100 reference labels (priority,
tracker, status and assignee names) to the configured endpoint. Nothing else is
sent: no journals, no attachments, no other issues, no user records beyond names
of assignable principals.

If that is not acceptable for a project, do not enable the Sensei module there,
or point the endpoint at a self-hosted model.

## Denial of service and cost

- One job per issue event, not per rule.
- `max_pending_proposals` stops further analysis for an issue that already has
  proposals waiting.
- Requests have a configurable timeout; 429/5xx get exactly one retry.
- `redmine_sensei:prune` bounds the diagnostic tables.

There is no per-project budget or rate limiter in 1.0.0. Run Sensei against a
provider account with its own quota, and watch `sensei_runs`.

## Reporting a vulnerability

Open a private report through the repository's security advisory page rather
than a public issue. Include the version, the configuration, and a reproduction.
