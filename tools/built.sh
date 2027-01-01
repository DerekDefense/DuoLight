#!/bin/bash
# Prints the number of the newest App run that built DuoLight.ipa from exactly this and still has it, or nothing. So a release doesn't
# need a Mac again. Everything has to be the same, also the tools and workflows, except what is only to be read and what prepares a release. Only runs of this repository count: a fork's pull request can upload files of the same name.
set -uo pipefail
cd "$(dirname "$0")/.."
: "${GITHUB_REPOSITORY:=DerekDefense/DuoLight}"
gh api "repos/$GITHUB_REPOSITORY/actions/artifacts?name=DuoLight&per_page=20" \
	-q '.artifacts[] | select(.expired | not) | .workflow_run | select(.head_repository_id == .repository_id) | "\(.id) \(.head_sha)"' |
while read -r run commit; do
	[[ $(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run" -q '"\(.path) \(.event)"') =~ ^\.github/workflows/app\.yml\ (push|workflow_dispatch)$ ]] || continue
	{ git cat-file -e "$commit" 2>/dev/null || git fetch -q origin "$commit"; } && git diff --quiet "$commit" HEAD -- . ':!docs' ':!README.md' ':!CHANGELOG.md' ':!tools/built.sh' ':!tools/number.sh' ':!.github/workflows/release.yml' && { echo "$run"; break; }
done
exit 0 # nothing found is an answer too
