# Nexus

My development hub to help me centralize and control my workflow

## Setup

Turn on the project's git hooks once per clone:

```sh
git config core.hooksPath .githooks
```

The `pre-commit` and `pre-push` hooks refuse commits on, and pushes to, the
default branch.
