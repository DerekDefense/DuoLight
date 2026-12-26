#!/bin/bash
# Prints the number of the newest App run that built DuoLight.ipa from exactly this source and still has it, or nothing. So a release
# doesn't need a Mac again. Only runs of this repository count: a fork's pull request can upload files of the same name.
set -uo pipefail
cd "$(dirname "$0")/.."
: "${GITHUB_REPOSITORY:=DerekDefense/DuoLight}"
gh api "repos/$GITHUB_REPOSITORY/actions/artifacts?name=DuoLight&per_page=20" \
	-q '.artifacts[] | select(.expired | not) | .workflow_run | select(.head_repository_id == .repository_id) | "\(.id) \(.head_sha)"' |
while read -r run commit; do
	[[ $(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run" -q '"\(.path) \(.event)"') =~ ^\.github/workflows/app\.yml\ push$ ]] || continue
	git fetch -q --depth 1 origin "$commit" && git diff --quiet FETCH_HEAD HEAD -- App Kit DuoLight.xcodeproj DuoLight-Info.plist tools/make_ipa.sh && { echo "$run"; break; }
done
exit 0 # nothing found is an answer too
