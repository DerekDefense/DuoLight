#!/bin/bash
# Runs on a GitHub Mac. Everything it finds goes into the log, pictures included, because the log can be read from anywhere:
#   tools/pictures_from_log.py LOG FOLDER
set -uo pipefail
cd "$(dirname "$0")/.."
say() { echo "[${SECONDS}s] $*"; }

build() { # destination
	xcodebuild -project DecoderTest.xcodeproj -scheme DecoderTest -destination "$1" -derivedDataPath build CODE_SIGNING_ALLOWED=NO build >build.log 2>&1
	local code=$?
	grep -E '(error|warning):' build.log | grep -v appintents | sort -u
	say "build for $1: exit $code"
	return $code
}

picture() { # simulator, display, name
	xcrun simctl io "$1" screenshot --display="$2" "$3.png" >/dev/null 2>&1 || { say "no picture of $3"; return; }
	sips -s format jpeg -s formatOptions 60 -Z 1500 "$3.png" --out "$3.jpg" >/dev/null
	base64 -i "$3.jpg" | fold -w 400 | sed "s/^/PICTURE $3 /"
	say "picture $3"
}

if [[ $1 == compile ]]; then
	build 'generic/platform=iOS'
	exit
fi

id=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
print([d["udid"] for r in json.load(sys.stdin)["devices"].values() for d in r if d["name"] == "iPhone Duo"][-1])')
xcrun simctl boot "$id" &
build 'generic/platform=iOS Simulator' || exit 1
xcrun simctl bootstatus "$id" >/dev/null; say "the Duo is on"
xcrun simctl install "$id" build/Build/Products/Debug-iphonesimulator/DecoderTest.app || exit 1
xcrun simctl launch --stdout="$PWD/app.log" --stderr="$PWD/app.err" "$id" com.derekdefense.duolight.decodertest -start || exit 1

# The two screens are the only ports of display class 0.
screens=$(xcrun simctl io "$id" enumerate | awk '/UUID:/ {id = $2} /Display class: 0/ {print id}')
say "screens: $(echo $screens)"
photograph() { local n=1; for s in $screens; do picture "$id" "$s" "$1-screen$n"; n=$((n + 1)); done; }

sleep 20; photograph running
for _ in {1..80}; do grep -q '^format, Mbps' app.log && break; sleep 5; done
sleep 3; photograph finished
cat app.log; tail -20 app.err
grep -q '^format, Mbps' app.log
