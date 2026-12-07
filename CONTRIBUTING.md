# Contributing

## Before you open an issue

- Confirm the version: **Administration → Plugins → Redmine Sensei**, and the
  `RedmineSensei::VERSION` constant in `lib/redmine_sensei.rb` agree.
- Confirm the prerequisites: Redmine 6.0 or newer, the `sensei` module enabled on
  the project, and a rule whose `trigger_event` matches what you did.
- Check `sensei_runs` first. Every model call, refusal and skip is recorded there
  with its reason, and most "nothing happened" reports are a `skipped` run.
- Read [docs/OPERATIONS.md](docs/OPERATIONS.md) → Troubleshooting.

A report that names the run status, the rule id and the Redmine/Ruby versions can
be acted on. "It does not work" cannot.

## Reporting a security problem

Do not open a public issue. Use GitHub's private vulnerability reporting on this
repository (Security → Advisories → Report a vulnerability) and give the version,
the configuration and the steps. See [docs/SECURITY.md](docs/SECURITY.md) for the
threat model — it saves a round trip if the behaviour is already documented as
deliberate.

## Sending a change

1. Open an issue describing the behaviour first if the change is more than a
   typo. It is cheaper to disagree about a design than about a diff.
2. Branch from `main`.
3. Keep the change surgical. One behaviour per pull request.
4. Add tests for the behaviour you introduce, in the existing test files.
5. Run the suite — see Testing in [README.md](README.md). It must be green.
6. Update the documentation in the same commit: `README.md`, `CHANGELOG.md` under
   the unreleased version, and `docs/*.md` if a contract changed.

## Rules this codebase enforces

These are not preferences; a pull request that breaks them will be asked to change.

- **No regular expressions.** Not in Ruby, not in tests, not in SQL. Parse with
  `split`, `partition`, `start_with?`, `end_with?`, `index`, or character
  iteration. `test/unit/locales_test.rb` is the worked example.
- **One writer.** Only `RedmineSensei::Applier` may write to an issue. Anything
  else that calls `safe_attributes=` on a ticket is a defect.
- **Determinism before trust.** Model output passes `RedmineSensei::Policy`
  before it is stored. Do not persist unvalidated values, and do not widen the
  whitelist as a shortcut.
- **Permissions first.** Any new controller action needs a `before_action` gate.
  Authorisation inside the action body does not halt execution.
- **No new hardcoded values.** Read settings, constants or the database.
- **No new gem dependencies** without a discussion; the plugin ships none of its
  own.
- **Do not edit Redmine core.** No file outside `plugins/redmine_sensei` belongs
  in a pull request.

## Commit messages

State the behaviour, not the file. `Fix: reject keeps a pending proposal pending`
beats `update controller`. Reference the issue number when there is one.

Do not add AI attribution of any kind — no `Co-authored-by` trailer naming a
model or vendor, no "generated with" line. Commits carry the human author only.

## Licence

Contributions are accepted under the MIT licence in [LICENSE](LICENSE).
