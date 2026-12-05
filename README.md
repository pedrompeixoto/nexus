# Nexus

My development hub to help me centralize and control my workflow

## Setup

Turn on the project's git hooks once per clone:

```sh
git config core.hooksPath .githooks
```

This replaces any global `core.hooksPath`, and hooks in `.git/hooks` stop
running.

The `pre-commit` and `pre-merge-commit` hooks refuse commits and merge commits
on the default branch. Git runs no such hook for cherry-pick, revert, rebase or
fast-forward merges, so those can still land on local `main`; the `pre-push`
hook refuses any push to the default branch, so they never leave the machine.
