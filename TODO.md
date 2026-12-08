# Pending work

State of 1.6.0 on 2026-12-08. Every line was verified against the code, the CI
runs or the database, not carried over from memory.

`README.md` describes what works, `CHANGELOG.md` describes what changed, this file
describes what is still open.

## Open

### 1. The `v1.6.0` tag predates the current work

- **Evidence**: `api.github.com/repos/Arean82/redmine_sensei/git/ref/tags/v1.6.0`
  resolves through tag object `29c833b` to commit `9108d63`, while `main` has moved
  on (the settings tabs, the Enabled gate, the multi-server MCP list). The release
  page body is current; the tag it points at is not.
- **State**: open. Moving a published tag is the maintainer's call:
  `git tag -f v1.6.0 && git push origin v1.6.0 --force`.

### 1a. Release pages are a published record

`docs/release-notes/1.5.0.md` and `1.6.0.md` were edited after publication, so they
no longer match what those releases shipped. Either accept that these files are
living documents, or restore the shipped text and note the correction in
`CHANGELOG.md`.

## Closed

### 2. GitHub Release published — done

The 1.6.0 release exists on GitHub; its body is maintained from
`docs/release-notes/1.6.0.md` with `gh release edit`. Superseded by item 1 above,
which is about the tag, not the release page.

- **Evidence**: `docs/images/` holds `proposal-review.png`, `runs.png`, `ask-panel.png`
  and `project-health.png`, captured from the live instance through the demo data in
  `script/sensei_demo_data.rb` and linked in the README "Screenshots" section.
- **State**: closed. The ask panel and project health pages need AI-first mode, which
  was set for the capture and restored to `default` afterwards.

### 5. CI was red on HEAD — fixed and green

The failure was `assigns`, which `rails-controller-testing` provides and Redmine
does not bundle; the test passed only on a machine that happened to have the gem.
Replaced with `assert_select`, and no `assigns` or `assert_template` remains. Run
4 on `8d6b442` reported all five jobs green (6.1 × 3.3 and 3.4; 7.0 × 3.3, 3.4 and
4.0). The suite has since grown; the current count is 526 runs, 1389
assertions, 0 failures, 0 errors, 0 skips on Ruby 3.3.8 (seeds 38274 and 777
included). Those numbers were first measured on commit `8d6b442`; they have since
been re-measured on the current working tree on three interpreters against
Redmine 7.0: Ruby 3.3.8, 3.4.8 and 4.0.1 each report 648 runs, 1793 assertions,
0 failures, 0 errors, 0 skips. The Redmine 6.1 legs still have no local
interpreter-independent run, so only the 7.0 side is locally proven.

### 6. REST API did not return `rejection_reason` — fixed

`proposal_json` now includes `rejection_reason`, `null` until a rejection. Two
functional tests cover it: the reason appears after a JSON reject and on the
follow-up show, and the key is present with a `null` value while pending.
Documented in `docs/API.md`.

### 7. Only English ships — accepted as final

Deliberate, and already documented in `docs/OPERATIONS.md` → Translations: an
unreviewed machine translation is worse than Redmine's own English fallback. The
tooling to add a locale exists and is enforced —
`rake redmine_sensei:locales LOCALE=<code> VERBOSE=1` plus the locale integrity
test. Adding a language is a translation task, not a code task, and it needs a
reviewer who speaks it.

### 8. Repository packaging was incomplete — fixed

`CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, root `SECURITY.md` (deferring to
`docs/SECURITY.md`), `.github/ISSUE_TEMPLATE/bug_report.md`,
`.github/ISSUE_TEMPLATE/feature_request.md`, `.github/PULL_REQUEST_TEMPLATE.md`,
and a CI status badge in the README. The badge renders the real workflow state.

### 9. Local test database needed a pgroonga-free schema — documented

`README.md` → Testing → "Running the suite on a machine that is not CI" now
explains both blockers with the commands: a bundle missing the `test` group
(`mocha` cannot load) and a `db/schema.rb` that enables `pgroonga`, which a
non-superuser role cannot create. It also states why CI hits neither.
`db/schema.rb` is never edited.

### 10. Sensei exposes no GraphQL types — by design

Redmine core has no GraphQL API and no GraphQL dependency; nothing here defines a
resolver, type or schema. `redmine_openapi` (a separate plugin, installed on this
instance) supplies GraphQL 2.6 through its own Gemfile, which Redmine's Gemfile
picks up. Its query root is static — `currentUser`, `projects`, `issues` — so
Sensei's proposals, runs, rules and audit entries are not reachable through
GraphQL. Exposing them would mean adding types to `redmine_openapi`.

Coexistence is verified: with both plugins loaded the suite was green (392 runs,
969 assertions at the time of that run), 21 Sensei routes, 4 OpenAPI routes and 2 GraphQL routes register
with no cross-plugin path collision, the locale files share no keys, the
permissions are distinct, and the OpenAPI document lists Sensei's routes as
API-capable because the controllers declare `accept_api_auth`.

### 11. Ghost text on the global hook — fixed

The completion script was mounted on `view_layouts_base_body_bottom`, so it
shipped on every page and failed invariant 48. It now renders from
`view_issues_form_details_bottom`, and invariant 48 asserts the registration
rather than the bare name.

### 12. Health report unreachable — fixed

`sensei_reports#show` called Redmine's generic `authorize` with no permission
mapped to it, so every request was refused, administrators included. It now has
`view_sensei_reports`, a project menu entry and a mode gate.

### 13. Inline completion ungated and unmetered — fixed

Needs `use_sensei_chat` on a real project, only runs in AI-first mode, and records
every call in `sensei_usages`.

### 14. API key stored in clear text — fixed

Encrypted on save with `ActiveSupport::MessageEncryptor`; every reader decrypts.

### 15. MCP resources incomplete — fixed

`resources/list` returns visibility-filtered attachment metadata instead of `[]`,
and a missing file is `-32602` instead of `-32603`.

### 16. Project custom fields — implemented

A rule declares `target_type`; project rules propose `name`, `description` and
`pcf_<id>` fields and are applied through `Project#safe_attributes`.

### 17. New surfaces undocumented — fixed

`docs/API.md` documents the report, completion and MCP resource endpoints;
`docs/SECURITY.md` lists their egress; the manual covers them in sections 31–32;
locale keys replaced the hardcoded strings.

### 18. Inline completion on the wiki editor — implemented and verified

The wiki editor has no callable form hook in this Redmine, so the script is
rendered from `view_layouts_base_html_head`, scoped to `wiki#edit` and behind
AI-first mode.

Verified by driving that hook with a real `WikiController` instance:
`sensei_wiki_completion_test.rb` asserts the wiki editor head HTML contains the
script with the project identifier and the `content[text]` selector, and that
`wiki#show`, `index`, `new`, `history`, `diff` and `annotate` do not, and that it
disappears in Default mode and while the plugin is disabled.

**What cannot be verified here:** the live `wiki#edit` page in this installation
answers 404. That is **not** this plugin — the same 404 reproduces with
`REDMINE_PLUGINS_DIRECTORY` pointing at an empty directory, so no plugin is loaded
at all. The log shows `Missing partial hooks/_view_wiki_form_bottom`, but no
registered hook listener and no core template references that partial, so the root
cause is in this installation's core/cache state, outside this plugin's scope.
An earlier revision of this file blamed the `additionals` Deface override; that
was a guess and did not survive checking (no Deface cache, no compiled override,
and the 404 persists with the plugin absent).

### 19. A rule can be bound to a skill — implemented

`kind` and `skill_key` are permitted by the controller and rendered as selects on
the rule form. A bound skill supplies the instruction and its tools; the rule keeps
its own whitelist and target. The binding is validated only when set or changed, so
a rule whose skill came from a removed plugin stays editable.

### 20. Wiki visibility claim corrected — fixed documentation

`docs/SECURITY.md` claimed Redmine "exposes wiki permissions per page". It does
not: `WikiPage#visible?` is `allowed_to?(:view_wiki_pages, project)`, and the
`protected` flag governs editing, not reading. The document now says the
project-level filter is exact rather than approximate.
