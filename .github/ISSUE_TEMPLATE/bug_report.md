---
name: Bug report
about: Something behaves differently from the documentation
labels: bug
---

## What happened

<!-- One sentence, then the detail. -->

## What you expected

<!-- Quote the README or docs line that led you to expect it. -->

## Steps to reproduce

1.
2.
3.

## Versions

- Redmine Sensei: <!-- Administration → Plugins, or RedmineSensei::VERSION -->
- Redmine:
- Rails:
- Ruby:
- Database and version:
- Provider (vendor and model):

## The rule involved

<!-- Paste the rule, with the instruction shortened and no secrets. -->

```
trigger_event:
allowed_fields:
auto_apply:
```

## What the run table says

<!-- sensei_runs: the newest row for this issue — status, error_message, details_payload.
     A `skipped` status usually explains the whole report. -->

## Anything else

<!-- Scheduler? MCP? Bulk action? Permission that matters? -->
