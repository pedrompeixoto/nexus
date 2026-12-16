#!/bin/sh
# Tag origin/main as a new version. GitHub Actions then tests, builds and
# publishes it (.github/workflows/release.yml).
#
#     apps/macos/scripts/release.sh 0.0.1

set -eu

version="${1#v}"
tag="v$version"
if ! printf '%s\n' "$version" | grep -Eqx '(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}'; then
    echo "'$1' isn't a version. Use three numbers, such as 0.0.1." >&2
    exit 1
fi

git fetch --quiet origin main
if [ -n "$(git ls-remote --tags origin "refs/tags/$tag")" ]; then
    echo "$tag is already on GitHub. Pick a new version." >&2
    exit 1
fi
if git rev-parse --quiet --verify "refs/tags/$tag" > /dev/null; then
    echo "$tag exists in this clone but not on GitHub. Delete it with: git tag -d $tag" >&2
    exit 1
fi

commit=$(git rev-parse origin/main)
git tag -a "$tag" "$commit" -m "Nexus $version"
if ! git push --quiet origin "refs/tags/$tag"; then
    git tag -d "$tag" > /dev/null
    echo "Couldn't push $tag, so nothing was released." >&2
    exit 1
fi
echo "Tagged $(git log -1 --format='%h %s' "$commit") as $tag."
echo "GitHub is building it now. Follow it with: gh run list --workflow release.yml"
