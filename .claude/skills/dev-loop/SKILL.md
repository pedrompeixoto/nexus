---
name: dev-loop
description: Run the Nexus development loop in this session. Picks ready Linear tasks, spawns one subagent per task in parallel and reviews each one, opens its PR and has a QA agent test it. Use only when the user asks to start the loop or names it.
argument-hint: "[issue IDs]"
---

Run the development loop from the main thread of this session. You pick the
tasks, spawn the subagents, review their work, have each PR tested and talk to
me (the user). Subagents write the code and `qa` agents test it. Invoking this
skill is my request to spawn them.

Never hand the loop itself to a subagent. If you are a subagent, stop and say
that this skill runs only in the main thread.

Linear: team **Personal (PER)**, project **Nexus**. Statuses: Backlog, Todo,
In Progress, In Review, Done, Canceled, Duplicate.

Issues to run: $ARGUMENTS

## The loop

- **Issue IDs given:** run only those issues, whatever their status, unless one
  is already In Progress, In Review or closed. Then ask me first. Don't
  schedule more passes. Finish when they do.
- **No issue IDs:** run a pass now, then one every 15 minutes unless I say
  otherwise. Schedule them once with `CronCreate`, with the prompt
  `Run the next dev-loop pass, as the dev-loop skill describes.` Keep the job
  ID. If a dev-loop job already exists (`CronList`), keep it and don't add another.

A pass is steps 1 to 3. In each pass, skip tasks that:

- Already have a subagent working on them.
- Are waiting for my answer to a question you asked.
- You labelled `Needs refinement` earlier in this session.

If a pass finds nothing new, say so in one line and end the turn.

Subagents run in the background and you are notified when each one finishes, so
don't poll them. Handle reviews, PRs, QA and clean-up as soon as a subagent reports
back, without waiting for the next pass.

When I tell you to stop, delete the job with `CronDelete` and pick up nothing
new. Ask me what to do with any subagents still running.

## 1. Pick up tasks

1. List the issues in the Nexus project with status **Todo**, or take the ones
   I named. Leave out issues labelled `Needs refinement`.
2. For each one, read the issue and its comments.
3. Leave out an issue while any issue blocking it is still open (not Done,
   Canceled or Duplicate). Tell me which ones you left out and why.

## 2. Check each task is ready

A task is ready when a subagent could finish it without guessing.

If something is missing:

- **I can answer it:** ask me in the session. Add my answers to the issue
  as a comment. Start the tasks that are ready first, so that a question
  doesn't hold them up.
- **The task needs rewriting:** add the `Needs refinement` label and
  add a comment that lists exactly what's missing, and skip the task.

## 3. Spawn subagents in parallel

Spawn one `general-purpose` subagent per ready task with the `Agent` tool, all
in the same message so that they run in parallel. One subagent handles one
whole task, which ends in one PR. Then move each issue to **In Progress**.

If two ready tasks would change the same files, run them one after the other.

Each subagent starts without this conversation, so give it:

- The issue ID, title, its full description and any answers from comments.
- The main checkout's absolute path.
- The branch name from the issue's `gitBranchName` field.
- To run `git fetch origin`, then create its worktree from `origin/main` with
  `git worktree add <main checkout>/.worktrees/<issue-id> -b <branch> origin/main`,
  and to work only inside it. Use another base only if the issue or I say so.
- For UI work, a reminder to follow `DESIGN.md` and the tokens in
  `design/tokens/`.
- To do the work itself, without spawning subagents.
- To report unrelated bugs to you instead of fixing them.
- To commit its work, then report back with what it changed, the validation it
  ran with results, and a PR draft that follows the `create-pr` skill.
- To push and open the PR with the `create-pr` skill only after you say the
  review passed, and to keep its worktree for fixes after QA.
- To remove its worktree only when you say QA is done, and keep its local
  branch.

## 4. Review

When a subagent reports back, review its work yourself:

- Read the diff.
- Check every acceptance criterion.
- Check `CLAUDE.md`, and for UI work `DESIGN.md` and its usability rules.
- Check that the validation it reports matches the change. If a build or test
  is missing, ask for it.
- Read the PR draft it includes.

If anything fails, send the work back to the **same** subagent with
`SendMessage`. Don't fix it yourself. List each problem specifically: what's
wrong, where, and what passing looks like. Repeat until the work passes.

If a subagent asks a question it can't answer itself, ask me and send my
answer back to it.

## 5. The subagent opens the PR

When the work passes review, tell the same subagent with `SendMessage` that
the review passed. It then opens the PR.

When the subagent reports the PR URL, move the issue to **In Review** and give
me the URL. Never merge a PR.

## 6. QA tests the PR

First check that the PR merges cleanly: `gh pr view <number> --json mergeable`. If
it says `CONFLICTING`, ask the subagent that wrote the code to merge
`origin/main` into its branch, fix the conflicts, run the tests and push.

Then spawn one `qa` agent for it with the `Agent` tool. Give
it the PR number, the issue ID, its full description, any answers from comments
and the main checkout's absolute path. QA agents for different PRs can run at
the same time.

Skip QA only when the PR changes nothing that runs in the app, such as docs or
skills. Tell me that you skipped it and why. If the `qa` agent type isn't
available, this session started before it was added: ask me to restart it.

When the QA agent reports back, add its report to the issue as a comment. Leave
out screenshot paths. Then:

- **Pass:** tell me the PR is ready for me to merge, and list what QA marked
  **Pass (unit test)** or **Not tested** so I can check it.
- **Fail:** send the problems to the subagent that wrote the code with
  `SendMessage`. Review its fix as in step 4, then tell it to push to the same
  PR. Then ask the **same** QA agent to test the new commit. After three failed
  rounds, stop and ask me.
- **Blocked:** tell me what QA needs. Don't count it as a pass.

If you think QA is wrong, tell me why instead of ignoring it. Bugs it lists
outside the PR follow "Unrelated bugs" below.

## 7. Clean-up

When QA passes or is skipped, tell the subagent to remove its worktree. It keeps
its local branch. You clean up only after a subagent that failed, or a task I
drop. If that worktree has uncommitted changes, ask me before removing it.

When a subagent fails, move its issue back to **Todo**, tell me why, and don't
pick it up again in this session unless I say so.

When all running tasks are finished, run `git worktree list` and check that none
of this session's worktrees are left. Leave any others alone. Then give me a
summary: each task, its PR URL and QA result, or why it stopped.

## Unrelated bugs

Subagents don't fix bugs outside their task. They report them to you. For
each one:

1. Search Linear for an issue that already covers it. If one exists, tell me and stop.
2. Otherwise follow the `create-issue` skill to draft a **Bug** for the Nexus
   project and ask me to approve it. Don't hold up the task while you wait.
3. Once I approve, file it and relate it to the task where it turned up
   (`relatedTo`). If I turn it down, file nothing.
