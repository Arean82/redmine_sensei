# Skills and tools

A **skill** names a capability: what it does, the instruction that drives it, and
which read-only tools it may call. A **tool** is one function the model can ask
for while it works — search issues, read an issue, list the project's versions.

A skill cannot write. It produces a proposal, exactly like a plain rule, and a
person still approves it. The whole section exists to make that boundary
explicit rather than implied.

## What a skill is

| Field | Meaning |
| --- | --- |
| `key` | Stable identifier: `a-z`, `0-9`, `.`, `-`, `_` only. Used by rules and by the routes |
| `label` | Human name shown in the admin screen |
| `description` | One line for the list; also pasted into the prompt by a test invoke |
| `kind` | `field_edit`, `note`, `report` or `classification` |
| `instruction` | What the model is asked to do |
| `tools` | Names of read-only tools this skill may call; each must be registered |
| `examples` | Free-text examples, one per line, shown on the skill screen |
| `read_only` | Contract flag. A tool declaring `false` is refused before it runs |
| `enabled` | Database skills only: a disabled skill disappears from the registry |
| `source` | `code` or `database` — set by the registry, not by a form |

| Kind | Intent |
| --- | --- |
| `field_edit` | Produce issue field changes, the classic rule output |
| `note` | Produce text a reviewer can paste into a journal note |
| `report` | Produce a summary across records |
| `classification` | Pick one value from a closed set (tracker, category, priority) |

## Two sources, one registry

`RedmineSensei::SkillRegistry` merges both and hands back one frozen
`RedmineSensei::Skill` value object, so nothing downstream needs to know where a
skill came from.

| Source | Where it lives | Who edits it |
| --- | --- | --- |
| `code` | `RedmineSensei.register_skill` in a plugin's `init.rb` | Nobody at runtime; it ships with the code |
| `database` | the `sensei_skills` table | An administrator, at *Administration → Sensei skills* |

Rules of the merge:

- a database skill **cannot shadow** a code skill with the same key — the form
  refuses the save and says so;
- the registry is rebuilt on every development reload, so it is designed to be
  reset rather than accumulated: `RedmineSensei.reset_skills!` empties it and
  re-registers the built-in tools;
- a named tool that does not exist fails at **registration**, in front of the
  person who can fix it, not at analysis time;
- a half-migrated installation logs a warning instead of breaking the admin page.

## Registering a skill from code

Another plugin can contribute a skill without touching this one:

```ruby
# init.rb of the contributing plugin
defined?(RedmineSensei) && RedmineSensei.respond_to?(:register_skill) &&
  RedmineSensei.register_skill(
    'invoice_triage',
    :label => 'Invoice triage',
    :description => 'Route incoming invoices to the right tracker.',
    :kind => 'classification',
    :instruction => 'Set the tracker to Invoices and the priority from the amount.',
    :tools => %w[search_issues read_issue],
    :examples => ['Amount over 10k EUR is urgent.']
  )
```

`RedmineSensei.register_skill` is the public entry point; it delegates to
`SkillRegistry.register`. A `:executor` callable is carried on the value object
for a caller that wants to run a skill without a model; nothing in this plugin
calls it, and test invoke always goes through the provider.

`read_only` is a statement of intent, never a permission. Only a **tool's** own
`read_only` declaration is enforced, and `Tools.execute` refuses a tool that
declares `false`; every built-in tool is read-only.

## Enabling a skill in a project

A skill is registered **once** and enabled **per project**. On the skills screen
the project count links to a checkbox list of every active project with the
Sensei module enabled.

- **No row means not enabled.** A newly registered skill appears in no project,
  so it cannot be used anywhere until somebody ticks a project.
- The screen posts the whole selection and the stored set is **replaced**, so
  unticking a project removes it.
- The gate is enforced in `SkillRunner`: a skill that is not enabled for the
  issue's project returns *"this skill is not enabled for the project"* and no
  provider call is made.
- `SenseiSkillProject.enabled_keys(project)` intersects the rows with the
  registry, so a skill deleted from the registry stops being available without a
  cleanup script.

## Test invoke

The skills screen lists every skill against every rule with a **Run** button
(`POST /sensei_skills/invoke/:skill_key` with `rule_id` and `issue_id`).

It calls `SkillRunner` with `persist: false`:

- the model is asked once, with the skill's instruction and the issue;
- the answer is filtered by the same `Policy` as a real analysis, so the
  whitelist, the value validation and the no-op removal all apply;
- the screen shows the rationale, the accepted fields, the dropped fields and
  the refused ones;
- **nothing is stored** — no proposal, no review work, no audit entry.

## Built-in tools

All six are read-only, and all six resolve records through `Issue.visible`, so a
tool can never read past the identity the run belongs to.

| Tool | Arguments | Returns |
| --- | --- | --- |
| `search_issues` | `query` | Ids and subjects of issues in the project matching the words |
| `read_issue` | `id` | Subject, description, status, priority, assignee, tracker, recent comments |
| `list_versions` | — | The project's versions with status and due date |
| `assignable_users` | — | Principals that may be assigned to this issue, with ids |
| `read_wiki_page` | `title` | The wiki page of the project |
| `find_related` | `limit` | Issues whose subject and description are close to this one |

Adding a tool from another plugin uses the same registry:

```ruby
RedmineSensei::Tools.register(
  'project_deadlines',
  :description => 'List the next deadlines of the project.',
  :parameters => { 'type' => 'object', 'properties' => {} },
  :handler => lambda { |context, _arguments| ProjectDeadlines.call(context.project).to_json }
)
```

The handler receives a `ToolContext` (`issue`, `identity`, `rule`, `run`) and the
parsed arguments, and must return a string or something that serialises to JSON.

## What the tool loop cannot do

| Limit | Enforced by |
| --- | --- |
| Call a tool that is not registered | `Tools.execute` raises `UnknownTool` |
| Run a tool that declares `read_only: false` | `Tools.execute` raises `WriteToolRefused` |
| Hang forever | each call is killed after `tool_timeout` (5 s, capped at 60) |
| Loop indefinitely | at most `max_tool_calls` calls per analysis (4, capped at 20); 0 disables the loop |
| Spend silently | every provider turn counts against the same daily budget as a normal call |
| Read a private issue | the tools query `Issue.visible(identity)` |
| Write anything | there is no write tool; writes live in `Applier`, behind approval |

`max_tool_calls` above zero with no tools named on the rule means no loop at all:
tools are opt-in per rule.

## How a rule relates to a skill

A rule carries a `kind` and an optional `skill_key`, both editable on the rule
form, and the skills screen counts the rules bound to each skill.

| What | Comes from |
| --- | --- |
| The instruction sent to the model | The **skill**, when one is bound; otherwise the rule's own `instruction` |
| The tools the loop may call | The union of the rule's tools and the bound skill's tools |
| The fields that may change | Always the **rule's** `allowed_fields` |
| The target (issue or project) | Always the rule |

So a skill supplies the reusable half — what the capability is and what it needs to
read — and the rule supplies the boundary a reviewer reads before approving. That
split is what stops a shared skill from widening what any one rule may write.

Binding is validated at save time and only when the binding itself is set or
changed: a rule whose skill came from a plugin that has since been removed stays
editable, speaks with its own instruction and cannot be locked out of the form.

`kind` is declarative today: it is validated and shown, and it records what the
rule produces, but the pipeline routes on the allowed fields rather than on the
kind. The one place it matters is documentation and the skills screen.
