#!/bin/bash
# Runs on a GitHub Mac: opens and folds a simulated Duo with duoctl and photographs the app on the screen in use.
# Read the result like any other run: tools/log.sh FOLDER RUN
set -uo pipefail
cd "$(dirname "$0")/.."
say() { echo "[${SECONDS}s] $*"; }
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
app=com.derekdefense.duolight

# MIT, by its own author: https://github.com/skarol/duoctl. Read before this commit was chosen; nothing newer is fetched.
commit=c6ff3e961a9858fb061907448e702d7d1617dc4a
git clone -q https://github.com/skarol/duoctl "$RUNNER_TEMP/duoctl" && git -C "$RUNNER_TEMP/duoctl" checkout -q $commit || exit 1
duo() { limit 90 python3 "$RUNNER_TEMP/duoctl/skills/duoctl/scripts/duoctl" "$@" 2>&1 | tr -d '\n ' | cut -c1-400; return "${PIPESTATUS[0]}"; }

id=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
print([d["udid"] for r in json.load(sys.stdin)["devices"].values() for d in r if d["name"] == "iPhone Duo"][-1])')
export DUOCTL_UDID=$id
xcrun simctl boot "$id" &
xcodebuild -project DuoLight.xcodeproj -scheme DuoLight -configuration Release -destination 'generic/platform=iOS Simulator' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build >build.log 2>&1 ||
	{ grep -A6 'error: ' build.log | cut -c1-300 | head -60; exit 1; }
say "built"
limit 300 xcrun simctl bootstatus "$id" -b >/dev/null; say "the Duo is on"
xcrun simctl install "$id" build/Build/Products/Release-iphonesimulator/DuoLight.app || exit 1

picture() { # name, seconds to wait first
	sleep "${2:-3}"
	duo screenshot "$1.png"; echo
	sips -s format jpeg -s formatOptions 80 -Z 1800 "$1.png" --out "$1.jpg" >/dev/null && base64 -i "$1.jpg" | fold -w 400 | sed "s/^/PICTURE $1 /"
	say "picture $1: $(sips -g pixelWidth -g pixelHeight "$1.png" | awk '/pixel/ {printf "%s ", $2}')"
}
start() { # stage
	limit 60 xcrun simctl terminate "$id" $app >/dev/null 2>&1
	limit 120 xcrun simctl launch --stdout="$PWD/app.log" --stderr="$PWD/app.err" "$id" $app -stage "$1"
	sleep 10
}

say "as it starts: $(duo state)"
say "opening: $(duo open --duration 1 || echo ' IT DID NOT OPEN')"
start home; picture inner-home
say "turning the home screen: $(duo rotate portrait || echo ' IT DID NOT TURN')"; picture inner-home-upright; duo rotate landscape >/dev/null
start tune; picture inner-tune
# The same game, held like a laptop: the upper half is the game, the lower half the controls.
say "half folded: $(duo hinge 110 || echo ' IT DID NOT FOLD')"; sleep 3
say "turned like a laptop: $(duo rotate portrait || echo ' IT DID NOT TURN')"; picture inner-laptop
start table; sleep 3; duo rotate portrait >/dev/null; picture inner-laptop-lens
duo open --duration 1 >/dev/null; duo rotate landscape >/dev/null
start compare; picture inner-compare 6

echo "--- one game, folded and unfolded"
say "closing: $(duo close --duration 1)"; start tune
for step in "closed:close" "open:open" "half-book:hinge 110" "half-laptop:rotate portrait" "open-again:open" "half-again:hinge 110" "laptop-again:rotate portrait" "closed-again:close"; do
	name=${step%%:*}
	# shellcheck disable=SC2086
	say "$name: $(duo ${step#*:} || echo ' THIS STEP FAILED')"
	picture "fold-$name" 4
done
echo "--- what the app said"; grep -E '^(FOLD|SCREEN|SAMPLE|TURN)' app.log

echo "--- the figures, folded and unfolded: they have to stay inside the screen, and the game in the screen's own pixels"
duo rotate landscape >/dev/null; duo open --duration 1 >/dev/null
# Check at each settled pose, before any lines from the next fold can appear.
check_screen() {
	local wanted=$1 from=$2 actual
	actual=$(tail -n "+$from" app.log | grep '^SCREEN ' | tail -1)
	[[ $actual == "SCREEN $wanted at "* ]] && say "ok: $wanted" || say "WRONG: expected $wanted, saw ${actual:-no new screen}"
}
start line-large; picture figures-open
check_screen "inner 2670 × 1878" 1
from=$(( $(wc -l <app.log) + 1 ))
say "closing: $(duo close --duration 1)"; picture figures-closed 4
check_screen "outer 2034 × 1398" "$from"
from=$(( $(wc -l <app.log) + 1 ))
say "opening: $(duo open --duration 1)"; picture figures-open-again 4
check_screen "inner 2670 × 1878" "$from"
start card-pad
say "closing: $(duo close --duration 1)"; picture figures-card-with-controller 4
crash=$(ls -t ~/Library/Logs/DiagnosticReports/DuoLight* 2>/dev/null | head -1)
[[ -z $crash ]] || { say "it crashed"; head -c 6000 "$crash"; }
true
