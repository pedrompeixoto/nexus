#!/bin/sh
# Print the version after the latest release tag.
#
#     apps/macos/scripts/next_version.sh patch    # 0.0.1 -> 0.0.2
#     apps/macos/scripts/next_version.sh minor    # 0.0.1 -> 0.1.0
#     apps/macos/scripts/next_version.sh major    # 0.0.1 -> 1.0.0

set -eu

latest=$(git tag --list 'v*' | grep -Ex 'v[0-9]+\.[0-9]+\.[0-9]+' | sort -V | tail -1)
latest="${latest#v}"
IFS=. read -r major minor patch <<VERSION
${latest:-0.0.0}
VERSION

case "${1:-}" in
    patch) echo "$major.$minor.$((patch + 1))" ;;
    minor) echo "$major.$((minor + 1)).0" ;;
    major) echo "$((major + 1)).0.0" ;;
    *) echo "usage: next_version.sh patch|minor|major" >&2; exit 1 ;;
esac
