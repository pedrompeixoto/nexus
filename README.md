# Nexus

My development hub to help me centralize and control my workflow

## Apps

Each app lives in its own folder under `apps/`.

| App | Folder | Stack |
|---|---|---|
| Nexus for macOS | [`apps/macos`](apps/macos) | SwiftUI, Swift 6, macOS 27+ |

To build and launch the macOS app: `mise run macos:run`. It needs Xcode.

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
