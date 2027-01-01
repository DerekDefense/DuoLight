#!/bin/bash
# Fetches the logs of this branch's newest App run (or the run given) and unpacks its pictures.   tools/log.sh FOLDER [RUN]
set -euo pipefail
repo=$(git -C "$(dirname "$0")" remote get-url origin | sed -E 's#.*[:/]([^/]+/[^/.]+)(\.git)?$#\1#')
run=${2:-$(gh api "repos/$repo/actions/workflows/app.yml/runs?per_page=1" --jq '.workflow_runs[0].id')}
mkdir -p "$1"
gh api "repos/$repo/actions/runs/$run/jobs" --jq '.jobs[]|[.id,.name,.status,.conclusion]|@tsv' | while IFS=$'\t' read -r id name status conclusion; do
	echo "== $name: $status $conclusion"
	[[ $status == completed && $conclusion != skipped ]] || continue
	gh api "repos/$repo/actions/jobs/$id/logs" 2>/dev/null | cut -c30- >"$1/$id.log" || { echo "no log"; continue; }
	sed -n '/^shell: /,/^Post job/p' "$1/$id.log" | grep -vE '^PICTURE|^shell:|^##' | cut -c1-500
	python3 -I "$(dirname "$0")/pictures_from_log.py" "$1/$id.log" "$1"
done
