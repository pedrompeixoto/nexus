---
name: create-pr
description: File a GitHub pull request for the current branch.
---

Open a GitHub pull request for the current branch with `gh`, linked to its
Linear issue.

## Steps
1. Find the issue ID in the branch name: `task/per-93-...` gives `PER-93`.
   If there's no ID or you're on `main`, stop and ask which issue the PR is for.
2. If `gh pr view` finds a PR already, share its link and stop. If there are
   uncommitted changes, ask before going on.
3. Read the issue (`get_issue`), `git log main..HEAD` and `git diff main...HEAD`.
4. Draft the title and description and wait for approval.
5. Once approved, run `git push -u origin HEAD` and
   `gh pr create --base main --title ... --body ...`, then reply with the URL.

## Title
`<ISSUE-ID> <Linear issue title>`, for example `PER-92 Add a Linear issue creation skill`.

## Description

```markdown
<1–3 sentences, no header: the problem, then how this PR fixes it. For example:
"Issues come out with a different structure every time. Add a `create-issue`
skill that files them from one template per type.">

## Changes
- <bullet points, each saying what changed and why. List meaningful changes,
  not every file, and don't focus on tests.>

## How to test
1. <Numbered steps a reviewer can follow to check that the change works. Include
   only steps specific to this change: what to do and what should happen. Leave
   out setup every reviewer does anyway, such as checking out the branch,
   installing dependencies or starting the app.>

## Validation
- `<command or check>`: <result>
<Only what you actually ran in this session, such as lint, unit tests,
builds or pipelines. If nothing was run, write "Not validated" and why.>
```
