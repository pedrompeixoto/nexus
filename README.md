# Nexus

My development hub to help me centralize and control my workflow

## Apps

Each app lives in its own folder under `apps/`.

| App | Folder | Stack |
|---|---|---|
| Nexus for macOS | [`apps/macos`](apps/macos) | SwiftUI, Swift 6, macOS 27+ |

To build and launch the macOS app: `mise run macos:run`. It needs Xcode.
Run its tests with `mise run macos:test`. ⌘K (or :) opens its command palette,
which finds every screen, action and loaded pull request. It signs in to GitHub with the
`gh` CLI's login, so install `gh` and run `gh auth login` once. While it runs,
it notifies you when someone comments on or replies to you in a PR; pick a
beep, a spoken alert or silence in Settings (⌘,). Its Dotfiles view clones
or pulls your dotfiles repo and runs its setup script with one button. Its
Agents view (⌘3) shows what every Claude Code session and subagent on this Mac
is doing, with a desk and a cat for each session, its transcript and its cost,
and alerts you when one needs you; connect Claude Code in Settings first. See
[`apps/macos/README.md`](apps/macos/README.md).

## Install

Download Nexus from [Releases](https://github.com/pedrompeixoto/nexus/releases).
Each release explains how to install and open it. It needs macOS 27.

## CI and releases

GitHub Actions runs the token check and the unit tests, and packages the app,
on every PR and every commit on `main`
([`ci.yml`](.github/workflows/ci.yml)). It skips that when only documentation
changed in a PR, or when a commit on `main` has the very files that passed in
its PR ([`needs_ci.sh`](.github/scripts/needs_ci.sh)).

To release what's on `main`, open the
[Release workflow](https://github.com/pedrompeixoto/nexus/actions/workflows/release.yml),
press **Run workflow** and pick what to release:

| Choice | Version after 0.0.1 |
|---|---|
| patch | 0.0.2 |
| minor | 0.1.0 |
| major | 1.0.0 |

[`release.yml`](.github/workflows/release.yml) runs the same checks, builds the
app with that version, tags the commit and publishes a GitHub release with the
zip, its checksum and notes from the merged PRs. If a check fails, it creates no
tag and no release.

From a terminal, `gh workflow run release.yml -f bump=patch` does the same.
`mise run release 0.0.2` releases an exact version by pushing its tag, and so
does any other `v0.0.2` tag on `main`. If that run fails, the tag stays.

Releases aren't signed with an Apple Developer ID or notarized yet, so macOS
blocks a copy downloaded with a browser until you allow it.

## Development loop

The `dev-loop` skill works through Nexus tasks in Linear. It runs in the main
thread of a Claude Code session and gives each task to a subagent:

```
/dev-loop            # check Linear every 15 minutes
/dev-loop PER-110    # run only the issues you name
```

It checks Linear while the session is open, until you tell it to stop. Each
time, it picks new tasks in **Todo** and checks each one has what it needs. If
a task doesn't, it asks you, or labels it `Needs refinement` with a comment on
what's missing. It runs several tasks at once and gives each to a subagent in
its own worktree. It reviews the work against the task's acceptance criteria.
Once the work passes, the subagent opens one PR for the task.

Then a QA agent builds the PR, uses the app and checks each acceptance
criterion. Problems go back to the subagent, which fixes them in the same PR,
and QA tests it again. The result is added to the Linear issue, with anything QA
couldn't test. When QA passes, the subagent removes its worktree and keeps its
local branch. You merge the PR.

If a subagent finds a bug outside its task, the loop drafts a Bug issue
and files it only after you approve it.

The skill is defined in
[`.claude/skills/dev-loop/SKILL.md`](.claude/skills/dev-loop/SKILL.md) and the
QA agent in [`.claude/agents/qa.md`](.claude/agents/qa.md). To test one PR
without the loop, ask for the QA agent, for example "run the qa agent on PR 15".

## Setup

The project's tasks run with [mise](https://mise.jdx.dev). Install it
(`brew install mise`), then once per clone trust the project's `mise.toml` and
turn on the git hooks:

```sh
mise trust
mise run setup    # runs: git config core.hooksPath .githooks
```

`mise tasks` lists every task.

This replaces any global `core.hooksPath`, and hooks in `.git/hooks` stop
running.

The `pre-commit` and `pre-merge-commit` hooks refuse commits and merge commits
on the default branch. Git runs no such hook for cherry-pick, revert, rebase or
fast-forward merges, so those can still land on local `main`; the `pre-push`
hook refuses any push to the default branch, so they never leave the machine.
