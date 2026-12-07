# Security policy

## Supported versions

Security fixes land on the newest released version. The current release is
`1.5.0`; older versions are not patched.

## Reporting a vulnerability

Do **not** open a public issue, and do not post the details in a discussion.

Use GitHub's private vulnerability reporting on this repository:
**Security → Advisories → Report a vulnerability**. If that is unavailable,
open an issue that says only that you have a security report and how to reach
you — no technical detail.

Please include:

- The plugin version (`RedmineSensei::VERSION`) and the Redmine, Rails and Ruby
  versions.
- The relevant settings with the API key and provider URL removed.
- The steps, the observed result, and the run row (`sensei_runs`) or audit row
  (`sensei_audit_entries`) where it went wrong.

You can expect an acknowledgement, an assessment of whether it is in scope, and
a fix or a written explanation of why the behaviour is intended.

## What counts as a vulnerability

- A way to make Sensei write a field the rule does not allow, or a value that
  bypasses `RedmineSensei::Policy`.
- A privilege escalation: a user reaching a proposal, run or audit entry they
  may not see, or applying one they may not apply.
- A way to make Sensei send issue data outside the instance, to any destination
  other than the one configured in the provider endpoint.
- Prompt injection that causes a write without a human approval where approval
  was required.
- Credential or API key disclosure, including through a log line or an error page.

## What is documented behaviour, not a vulnerability

Read [docs/SECURITY.md](docs/SECURITY.md) before reporting. These are by design:

- The configured provider receives issue subject, description, journals and the
  fields the rule allows. That is the feature.
- The provider's answer is untrusted: it is filtered, then a human approves it.
  A model that returns a malicious field produces a rejected field, not a write.
- A user who may edit an issue may apply a proposal for it — Redmine's own
  permissions decide, and Sensei does not add a second layer of its own.
- `auto_apply` writes without a human in the loop, deliberately. Turning it on
  is the administrator's decision, and it is recorded in the audit trail.
- The MCP endpoint is off until an administrator enables it, and it authenticates
  with Redmine API keys and project permissions.

## Out of scope

Redmine itself, the model provider, and the reverse proxy in front of Redmine.
Report those upstream.
