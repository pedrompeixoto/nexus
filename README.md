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
or pulls your dotfiles repo and runs its setup script with one button. See
[`apps/macos/README.md`](apps/macos/README.md).

## Agents

The team lead agent works through Nexus tasks in Linear and assigns them to sub agents:

```sh
mise run team-lead    # runs: claude --agent team-lead
```

It checks Linear every 15 minutes while the session is open, until you tell
it to stop. Each time, it picks new tasks in **Todo** and checks each one has
what it needs. If a task
doesn't, it asks you, or labels it `Needs refinement` with a comment on
what's missing. It runs several tasks at once and gives each to a subagent in
its own worktree. It reviews the work against the task's acceptance criteria.
Once the work passes, the subagent opens one PR for the task and removes its
worktree. It keeps its local branch.

If a subagent finds a bug outside its task, the team lead drafts a Bug issue
and files it only after you approve it.

The agent is defined in
[`.claude/agents/team-lead.md`](.claude/agents/team-lead.md).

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
