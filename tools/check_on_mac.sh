#!/bin/bash
# Runs on a GitHub Mac. Everything it finds goes into the log, pictures included, because the log can be read from anywhere:
#   tools/pictures_from_log.py LOG FOLDER
#   check_on_mac.sh compile            builds for real devices
#   check_on_mac.sh look "DEVICE" STAGES...   photographs the app's screens on a simulator
# A stage can say more: home@light, home@dark:blue (with a colour), home@light:mint+pictures (games have pictures of their own)
set -uo pipefail
cd "$(dirname "$0")/.."
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }   # seconds, command: macOS has no `timeout`
say() { echo "[${SECONDS}s] $*"; }

build() { # destination
	xcodebuild -project DuoLight.xcodeproj -scheme DuoLight -configuration Release -destination "$1" -derivedDataPath build CODE_SIGNING_ALLOWED=NO build >build.log 2>&1
	local code=$?
	grep -E '(error|warning): |BUILD' build.log | grep -vE 'appintents|Kit/Sources/(CEngine|PyroWave)' | sort -u | cut -c1-400 | head -150
	[[ $code == 0 ]] || grep -A6 -E 'error: ' build.log | grep -vE '^\s*(cd|builtin)' | cut -c1-300 | head -150
	say "build for $1: exit $code"
	return $code
}

picture() { # simulator, display, name
	limit 60 xcrun simctl io "$1" screenshot --display="$2" "$3.png" >/dev/null 2>&1 || { say "no picture of $3"; return; }
	sips -s format jpeg -s formatOptions 75 -Z 1800 "$3.png" --out "$3.jpg" >/dev/null
	base64 -i "$3.jpg" | fold -w 400 | sed "s/^/PICTURE $3 /"
	say "picture $3"
}

if [[ $1 == compile ]]; then
	grep -h -A24 'struct ReservedRegion ' "$(xcrun --sdk iphoneos --show-sdk-path)"/System/Library/Frameworks/SwiftUICore.framework/Modules/SwiftUICore.swiftmodule/arm64e-apple-ios.swiftinterface | grep var
	echo "--- ways to fold a simulated Duo?"
	ls "$(xcode-select -p)/Applications" "$(xcode-select -p)/usr/bin" | grep -iE 'app$|sim|device|hub' | tr '\n' ' '; echo
	limit 20 xcrun simctl help 2>&1 | grep -iE '^\s+[a-z_]+' | cut -c1-110
	limit 20 xcrun simctl help ui 2>&1 | head -40
	limit 20 xcrun simctl help io 2>&1 | head -40
	build 'generic/platform=iOS'
	exit
fi

device=$2; shift 2
id=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
print([d["udid"] for r in json.load(sys.stdin)["devices"].values() for d in r if d["name"] == sys.argv[1]][-1])' "$device")
xcrun simctl boot "$id" &
build 'generic/platform=iOS Simulator' || exit 1
xcrun simctl bootstatus "$id" >/dev/null; say "$device is on"
xcrun simctl install "$id" build/Build/Products/Release-iphonesimulator/DuoLight.app || exit 1
# The real screens are the only ports of display class 0.
screens=$(xcrun simctl io "$id" enumerate | awk '/UUID:/ {id = $2} /Display class: 0/ {print id}')
say "screens: $(echo $screens)"
short=$(tr -dc 'A-Za-z' <<<"$device")
for wanted in "$@"; do
	IFS='@:+' read -r stage look shade pictures <<<"$wanted"; name=$short-$(tr '@:+' '---' <<<"$wanted")
	limit 30 xcrun simctl ui "$id" appearance "${look:-dark}"
	limit 60 xcrun simctl terminate "$id" com.derekdefense.duolight >/dev/null 2>&1
	limit 120 xcrun simctl launch --stdout="$PWD/app.log" --stderr="$PWD/app.err" "$id" com.derekdefense.duolight -stage "$stage" ${shade:+-shade "$shade"} ${pictures:+-pictures YES} || { say "couldn't open $wanted"; continue; }
	[[ $stage == checks ]] && sleep 45 || sleep 12
	say "opened $wanted"
	n=1; for s in $screens; do picture "$id" "$s" "$name-$n"; n=$((n + 1)); done
	grep -E 'CHECK|SCREEN|ASKING|Fatal|error' app.log app.err | cut -c1-300 | head -20
done
crash=$(ls -t ~/Library/Logs/DiagnosticReports/DuoLight* 2>/dev/null | head -1)
[[ -z $crash ]] || { say "it crashed"; head -c 6000 "$crash"; }
true
