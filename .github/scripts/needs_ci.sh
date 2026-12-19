#!/bin/sh
# Say whether a commit needs the macOS jobs: `run=true` or `run=false`, for
# $GITHUB_OUTPUT. Whatever can't be found out needs them.
#
#     .github/scripts/needs_ci.sh pull_request <number>
#     .github/scripts/needs_ci.sh push <commit>
#
# Needs GH_TOKEN and GITHUB_REPOSITORY.

set -eu

event="${1:?usage: needs_ci.sh pull_request <number> | push <commit>}"
subject="${2:?usage: needs_ci.sh pull_request <number> | push <commit>}"
repo="repos/$GITHUB_REPOSITORY"

answer() {
    echo "$2" >&2
    echo "run=$1"
    exit 0
}

case "$event" in
    pull_request)
        # A renamed file counts under both names.
        files=$(gh api --paginate "$repo/pulls/$subject/files" --jq '.[] | .filename, (.previous_filename // empty)') || files=""
        [ -n "$files" ] || answer true "Can't tell which files changed."
        # Neither the app, its tests nor the generated tokens read these.
        other=$(echo "$files" | grep -Ev '^[^/]*\.md$|^apps/macos/README\.md$|^\.claude/|^design/[^/]*$' | head -1)
        [ -z "$other" ] || answer true "$other changed."
        answer false "Only documentation changed."
        ;;
    push)
        # Merging a PR that was up to date gives main the very files that were
        # tested in the PR.
        tree=$(gh api "$repo/git/commits/$subject" --jq .tree.sha) || tree=""
        heads=$(gh api "$repo/commits/$subject/pulls" --jq '.[] | select(.merged_at != null) | .head.sha') || heads=""
        for head in $heads; do
            head_tree=$(gh api "$repo/git/commits/$head" --jq .tree.sha) || continue
            [ -n "$tree" ] && [ "$head_tree" = "$tree" ] || continue
            # The newest run, so one that failed since doesn't count as passed.
            result=$(gh api "$repo/actions/workflows/ci.yml/runs?head_sha=$head&event=pull_request&per_page=1" \
                --jq '.workflow_runs[0].conclusion') || continue
            [ "$result" = success ] || continue
            answer false "The same files passed in the PR, as $head."
        done
        answer true "These files haven't been tested yet."
        ;;
    *)
        answer true "Don't know about $event."
        ;;
esac
