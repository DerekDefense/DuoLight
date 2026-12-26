#!/bin/bash
# Before a release: is $VERSION a new number, and do the Xcode project and the changelog have it? Runs in the Release workflow.
set -uo pipefail
cd "$(dirname "$0")/.."
stop() { echo "::error::$*"; exit 1; }
[[ $GITHUB_REF == "refs/heads/$DEFAULT" ]] || stop "Releases are made from $DEFAULT."
[[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || stop "A version looks like this: 1.0.3"
[[ $(grep -oE 'MARKETING_VERSION = [^;]+' DuoLight.xcodeproj/project.pbxproj | sort -u) == "MARKETING_VERSION = $VERSION" ]] || stop "The Xcode project doesn't say $VERSION everywhere."
grep -qE "^## ${VERSION//./\\.} " CHANGELOG.md || stop "CHANGELOG.md says nothing about $VERSION."
grep -q "DerekDefense ssh-ed25519 " docs/security.md || stop "docs/security.md doesn't name the key that releases are signed with."
tags=$(gh api "repos/$GITHUB_REPOSITORY/tags?per_page=100" -q '.[].name') || stop "GitHub didn't say what is published."
before=$(sed -nE 's/^v([0-9]+(\.[0-9]+)+)$/\1/p' <<<"$tags")
[[ $(printf '%s\n' $before "$VERSION" | sort -V | tail -1) == "$VERSION" ]] && ! grep -qxF "$VERSION" <<<"$before" || stop "$VERSION isn't newer than what is published:" $before
echo "$VERSION is new"
