---
name: create-issue
description: Create a Linear issue (bug, feature, or task)
---

Create an issue in Linear via the Linear MCP server.

## Defaults
- Team: Personal (PER)
- Project: Nexus
- status: backlog unless the user says otherwise
- Priority: 3 (medium) unless the user says otherwise

## Issue types
Use the linear app labels to identify the task:

- **Bug** — Something that worked, or should work, is broken. Existing behavior
  differs from what's expected (errors, crashes, wrong output, regressions).
- **Feature** — New capability or a change in behavior that users will notice.
  Adds value that doesn't exist today.
- **Task** — Work that needs doing but isn't fixing broken behavior or adding
  user-facing functionality: refactors, dependency upgrades, config, docs,
  CI/infra, cleanup. 

## Steps
1. Search Linear for similar open issues; if one exists ask before creating a new one.
2. Classify the issue; skip this step if an issue type was already specified.
3. Draft the issue using the template below and ask for approval.
4. Create the issue and reply with its ID and URL when approved.

## Title
Short and imperative describing the work to do.
Examples: "Normalize emails before auth lookup", "Verify webhook signatures", "Parallelize the test suite"

## Templates

Open issues with what's wrong or missing, then what to do.

Copy the template's structure exactly: every section is a `##` Markdown
header, never bold text or an inline label. Replace the `<...>` and `...`
placeholders with the issue's content.

### Bug

```markdown
<What's broken>. <Fix it>.

## Steps to reproduce
1. ...

## Expected
...

## Actual
...

## Acceptance criteria
- [ ] ...
```

Example opening: "Users can't log in with an email that has uppercase letters. Normalize emails to lowercase before auth lookup."

### Feature

```markdown
<What users can't do>. <Build what lets them>.

## Details
The approach, edge cases, and what's out of scope.

## Acceptance criteria
- [ ] ...
```

Example opening: "Can't validate webhook payloads. Implement signature verification on incoming webhooks."

### Task

```markdown
<What's wrong or missing internally>. <The work>.

## Details
The specifics of the work.

## Acceptance criteria
- [ ] ...
```

Example opening: "CI takes 15 minutes because tests run serially. Parallelize the test suite."
