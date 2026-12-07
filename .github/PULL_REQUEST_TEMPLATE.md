# Pull request

## What this changes

<!-- The behaviour, not the files. -->

## Why

<!-- The bug, the gap, or the issue number. -->

## Verification

<!-- Paste the suite result. A pull request without it is not reviewable. -->

```
runs, assertions, failures, errors, skips
```

- [ ] Tests added or updated for the behaviour in this change
- [ ] `README.md` / `CHANGELOG.md` / `docs/` updated where a contract changed
- [ ] No regular expression introduced anywhere
- [ ] No file outside `plugins/redmine_sensei` touched
- [ ] No new gem dependency
- [ ] No AI attribution in the commit message

## Safety checklist

- [ ] Only `RedmineSensei::Applier` writes to an issue
- [ ] New controller actions are gated in a `before_action`
- [ ] `RedmineSensei::Policy` still rejects anything the rule does not allow
