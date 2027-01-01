#!/bin/bash
# Before a release: is $VERSION a new number, and do the Xcode project and the changelog have it? Runs in the Release workflow.
set -uo pipefail
cd "$(dirname "$0")/.."
stop() { echo "::error::$*"; exit 1; }
[[ $GITHUB_REF == "refs/heads/$DEFAULT" ]] || stop "Releases are made from $DEFAULT."
[[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ ]] || stop "A version looks like this: 1.0.3, or 1.0.3-beta.1 for a prerelease"
# iOS knows only numbers, so the project has 1.0.3 for it, and beside it what comes after, such as -beta.1. The app shows both.
project() { grep -oE "$1 = [^;]+" DuoLight.xcodeproj/project.pbxproj | sort -u | sed 's/.* = //' | tr -d '"'; }
said=$(project MARKETING_VERSION)$(project PRERELEASE)
[[ $said == "$VERSION" ]] || stop "The Xcode project says $said and not $VERSION everywhere. See MARKETING_VERSION and PRERELEASE."
grep -qE "^## ${VERSION//./\\.} " CHANGELOG.md || stop "CHANGELOG.md says nothing about $VERSION."
grep -q "DerekDefense ssh-ed25519 " docs/security.md || stop "docs/security.md doesn't name the key that releases are signed with."
tags=$(gh api "repos/$GITHUB_REPOSITORY/tags?per_page=100" -q '.[].name') || stop "GitHub didn't say what is published."
# A prerelease comes after everything there is, and a release after the other releases. To sort, 1.0.3~beta.1 is before 1.0.3.
[[ $VERSION == *-* ]] && beta='(-beta\.[0-9]+)?' || beta=
before=$(sed -nE "s/^v([0-9]+(\.[0-9]+)+$beta)\$/\1/p" <<<"$tags")
[[ $(printf '%s\n' $before "$VERSION" | tr - '~' | sort -V | tail -1 | tr '~' -) == "$VERSION" ]] && ! grep -qxF "$VERSION" <<<"$before" || stop "$VERSION isn't newer than what is published:" $before
echo "$VERSION is new"
