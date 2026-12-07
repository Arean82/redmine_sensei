---
name: Feature request
about: Propose a behaviour that does not exist yet
labels: enhancement
---

## The problem

<!-- What you are trying to do today, and where Sensei stops you. -->

## The behaviour you want

<!-- Concrete: inputs, what changes, what does not. -->

## Why the existing surface cannot do it

<!-- Sensei has REST, MCP, rules, custom fields, budgets, scheduling and revert.
     Say which of those was tried and why it fell short. -->

## Does this touch the safety model?

<!-- Answer all four. Any "yes" means the design needs more than a code change. -->

- [ ] It would let a model propose a field the rule whitelist does not allow.
- [ ] It would let a write happen without a human approval where approval is
      currently required.
- [ ] It would send issue data to a destination other than the configured
      provider endpoint.
- [ ] It would need a new gem or a change to Redmine core.

## Alternatives considered

<!-- Including: is this better solved by a context provider hook, or in another
     plugin (for example redmine_openapi for GraphQL)? -->
