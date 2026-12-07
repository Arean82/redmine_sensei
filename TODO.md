# Pending work

State of 1.4.2 on 2026-12-07. Every line was verified against the code, the CI
runs or the database, not carried over from memory.

`README.md` describes what works, `CHANGELOG.md` describes what changed, this file
describes what is still open.

## Open

### 1. CI is red on HEAD — fix written, not pushed

- **Evidence**: run `47770595453` (HEAD `a6b43b2`) failed all 5 jobs; run
  `47769092925` failed the same way, at "Run the plugin test suite" with
  `NoMethodError: assigns has been extracted to a gem` in
  `test/functional/sensei_proposals_controller_test.rb`.
- **Cause**: `assigns` lives in `rails-controller-testing`, which Redmine's Gemfile
  does not include. The test passed locally only because a private bundle had it.
- **State**: fixed — the assertion is `assert_select` on the proposal row, and no
  use of `assigns` or `assert_template` remains. Full suite: 246 runs,
  598 assertions, 0 failures, 0 errors, 0 skips. Uncommitted.
- **Done when**: the commit is pushed and run 4 shows all 5 jobs green
  (6.1 × 3.3 and 3.4; 7.0 × 3.3, 3.4 and 4.0).
- The earlier database failure (`PG::InvalidParameterValue:
  transaction_isolation`) is already resolved: "Prepare the test database" passes
  on every job.

### 2. No GitHub Release published

- **Evidence**: `GET /repos/Arean82/redmine_sensei/releases` returns `[]`. The
  existing `v1.4.1` tag points at `8d6b442`; the work since then needs `v1.4.2`.
- **State**: the release body is written and ready at
  `docs/release-notes/1.4.2.md`. Publishing needs repository write access, which
  this session does not have.
- **Done when**: the release exists on GitHub, created from the tag with that file
  as its notes.

### 3. No screenshots in the README

- **Evidence**: no `docs/images/` directory; the README carries no image beyond the
  badge row.
- **State**: blocked, not skipped. A screenshot has to be taken of a running
  instance signed in as an administrator; this session has no instance credentials
  and will not fabricate a UI image.
- **Done when**: the review page and the runs page are captured and embedded in the
  README's Review workflow section.

## Closed

### 4. REST API did not return `rejection_reason` — fixed

`proposal_json` now includes `rejection_reason`, `null` until a rejection. Two
functional tests cover it: the reason appears after a JSON reject and on the
follow-up show, and the key is present with a `null` value while pending.
Documented in `docs/API.md`.

### 5. Only English ships — accepted as final

Deliberate, and already documented in `docs/OPERATIONS.md` → Translations: an
unreviewed machine translation is worse than Redmine's own English fallback. The
tooling to add a locale exists and is enforced —
`rake redmine_sensei:locales LOCALE=<code> VERBOSE=1` plus the locale integrity
test. Adding a language is a translation task, not a code task, and it needs a
reviewer who speaks it.

### 6. Repository packaging was incomplete — fixed

`CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, root `SECURITY.md` (deferring to
`docs/SECURITY.md`), `.github/ISSUE_TEMPLATE/bug_report.md`,
`.github/ISSUE_TEMPLATE/feature_request.md`, `.github/PULL_REQUEST_TEMPLATE.md`,
and a CI status badge in the README. The badge renders the real workflow state.

### 7. Local test database needed a pgroonga-free schema — documented

`README.md` → Testing → "Running the suite on a machine that is not CI" now
explains both blockers with the commands: a bundle missing the `test` group
(`mocha` cannot load) and a `db/schema.rb` that enables `pgroonga`, which a
non-superuser role cannot create. It also states why CI hits neither.
`db/schema.rb` is never edited.

### 8. Sensei exposes no GraphQL types — by design

Redmine core has no GraphQL API and no GraphQL dependency; nothing here defines a
resolver, type or schema. `redmine_openapi` (a separate plugin, installed on this
instance) supplies GraphQL 2.6 through its own Gemfile, which Redmine's Gemfile
picks up. Its query root is static — `currentUser`, `projects`, `issues` — so
Sensei's proposals, runs, rules and audit entries are not reachable through
GraphQL. Exposing them would mean adding types to `redmine_openapi`.

Coexistence is verified: with both plugins loaded the suite is green (246 runs,
598 assertions), 21 Sensei routes, 4 OpenAPI routes and 2 GraphQL routes register
with no cross-plugin path collision, the locale files share no keys, the
permissions are distinct, and the OpenAPI document lists Sensei's routes as
API-capable because the controllers declare `accept_api_auth`.
