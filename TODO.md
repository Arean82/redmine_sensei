# Pending work

State of 1.6.0 on 2026-12-07. Every line was verified against the code, the CI
runs or the database, not carried over from memory.

`README.md` describes what works, `CHANGELOG.md` describes what changed, this file
describes what is still open.

## Open

### 1. No GitHub Release published

- **Evidence**: no GitHub Release has been published from this work. The release
  body for this version is written and ready at `docs/release-notes/1.6.0.md`.
- **State**: blocked on repository write access, which this session does not have.
  Tagging and publishing are the maintainer's steps.
- **Done when**: the release exists on GitHub, created from the tag with that file
  as its notes.

### 2. No screenshots in the README

- **Evidence**: no `docs/images/` directory; the README carries no image beyond the
  badge row.
- **State**: blocked, not skipped. A screenshot has to be taken of a running
  instance signed in as an administrator; this session has no instance credentials
  and will not fabricate a UI image.
- **Done when**: the review page and the runs page are captured and embedded in the
  README's Review workflow section.

### 3. A rule cannot be bound to a skill from the form

- **Evidence**: `sensei_rules` has `kind` and `skill_key`, the skills screen counts
  the rules bound to each skill, and `SenseiRule#skill?` reads the column. The rule
  form (`app/views/sensei_rules/_form.html.erb`) has no field for either, and
  `SenseiRulesController#rule_params` does not permit them, so a binding can only
  be set from the console.
- **Also true**: `Analyzer` does not read `skill_key` or `kind`. An analysis uses
  the rule's own `instruction`, its own `tools_payload` and its own
  `allowed_fields`; the routing decision uses the allowed fields, not `kind`.
  `docs/SKILLS.md` states this explicitly rather than implying otherwise.
- **Not a safety gap**: an unset binding cannot widen anything. It is a missing
  editing surface plus unused bookkeeping, not a bypass.
- **Done when**: the form offers `kind` and a `skill_key` select, and either the
  analyzer uses the bound skill's instruction or the columns are dropped.

## Closed

### 4. CI was red on HEAD — fixed and green

The failure was `assigns`, which `rails-controller-testing` provides and Redmine
does not bundle; the test passed only on a machine that happened to have the gem.
Replaced with `assert_select`, and no `assigns` or `assert_template` remains. Run
4 on `8d6b442` reported all five jobs green (6.1 × 3.3 and 3.4; 7.0 × 3.3, 3.4 and
4.0). The current suite is 392 runs, 969 assertions, 0 failures, 0 errors,
0 skips.

### 5. REST API did not return `rejection_reason` — fixed

`proposal_json` now includes `rejection_reason`, `null` until a rejection. Two
functional tests cover it: the reason appears after a JSON reject and on the
follow-up show, and the key is present with a `null` value while pending.
Documented in `docs/API.md`.

### 6. Only English ships — accepted as final

Deliberate, and already documented in `docs/OPERATIONS.md` → Translations: an
unreviewed machine translation is worse than Redmine's own English fallback. The
tooling to add a locale exists and is enforced —
`rake redmine_sensei:locales LOCALE=<code> VERBOSE=1` plus the locale integrity
test. Adding a language is a translation task, not a code task, and it needs a
reviewer who speaks it.

### 7. Repository packaging was incomplete — fixed

`CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, root `SECURITY.md` (deferring to
`docs/SECURITY.md`), `.github/ISSUE_TEMPLATE/bug_report.md`,
`.github/ISSUE_TEMPLATE/feature_request.md`, `.github/PULL_REQUEST_TEMPLATE.md`,
and a CI status badge in the README. The badge renders the real workflow state.

### 8. Local test database needed a pgroonga-free schema — documented

`README.md` → Testing → "Running the suite on a machine that is not CI" now
explains both blockers with the commands: a bundle missing the `test` group
(`mocha` cannot load) and a `db/schema.rb` that enables `pgroonga`, which a
non-superuser role cannot create. It also states why CI hits neither.
`db/schema.rb` is never edited.

### 9. Sensei exposes no GraphQL types — by design

Redmine core has no GraphQL API and no GraphQL dependency; nothing here defines a
resolver, type or schema. `redmine_openapi` (a separate plugin, installed on this
instance) supplies GraphQL 2.6 through its own Gemfile, which Redmine's Gemfile
picks up. Its query root is static — `currentUser`, `projects`, `issues` — so
Sensei's proposals, runs, rules and audit entries are not reachable through
GraphQL. Exposing them would mean adding types to `redmine_openapi`.

Coexistence is verified: with both plugins loaded the suite is green (392 runs,
969 assertions), 21 Sensei routes, 4 OpenAPI routes and 2 GraphQL routes register
with no cross-plugin path collision, the locale files share no keys, the
permissions are distinct, and the OpenAPI document lists Sensei's routes as
API-capable because the controllers declare `accept_api_auth`.
