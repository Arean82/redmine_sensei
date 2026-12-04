# Changelog

## 1.0.0

First release.

- Rules per project (or global) triggered by issue creation or governed updates.
- OpenAI-compatible provider client with one retry on 429/5xx and a configurable
  timeout.
- Deterministic policy: field whitelist, id/value validation against Redmine
  data, no-op removal.
- Review workflow: issue-page proposals, proposals list, approve, reject, revert.
- Audit trail with before/after values and actors.
- Optional auto-apply, limited to description, priority and assignee.
- Stale detection so an approval cannot overwrite someone else's edit.
- REST API for listing, showing, approving, rejecting and reverting proposals,
  plus a manual analysis trigger.
- Runs page and `redmine_sensei:prune` / `redmine_sensei:stats` rake tasks.
- Provider key can be supplied through `REDMINE_SENSEI_API_KEY`.
