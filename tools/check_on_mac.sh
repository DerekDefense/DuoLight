#!/bin/bash
# Photographs DuoLight's screens on a simulator, on a GitHub Mac (Actions, App, Run workflow). The pictures go into the log, because
# the log can be read from anywhere: tools/log.sh FOLDER
#   tools/check_on_mac.sh "DEVICE, DEVICE" STAGES...
# A stage is a screen of `Staging` in App/Model.swift, and can say more: home@light, home@dark:blue (with a colour),
# home@light:mint+pictures (games have pictures of their own)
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

devices=$1; shift
build 'generic/platform=iOS Simulator' || exit 1
photograph() { # device, stages...
local device=$1; shift
id=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
print([d["udid"] for r in json.load(sys.stdin)["devices"].values() for d in r if d["name"] == sys.argv[1]][-1])' "$device")
xcrun simctl boot "$id" &
xcrun simctl bootstatus "$id" >/dev/null; say "$device is on"
xcrun simctl install "$id" build/Build/Products/Release-iphonesimulator/DuoLight.app || return 1
# The real screens are the only ports of display class 0.
screens=$(xcrun simctl io "$id" enumerate | awk '/UUID:/ {id = $2} /Display class: 0/ {print id}')
say "screens: $(echo $screens)"
short=$(tr -dc 'A-Za-z' <<<"$device")
for wanted in "$@"; do
	IFS='@:+' read -r stage look shade pictures <<<"$wanted"; name=$short-$(tr '@:+' '---' <<<"$wanted")
	limit 30 xcrun simctl ui "$id" appearance "${look:-dark}"
	limit 60 xcrun simctl terminate "$id" com.derekdefense.duolight >/dev/null 2>&1
	if [[ $stage == asleep ]]; then sudo tcpdump -i pktap,all -nn -s 0 -w wake.pcap 'udp port 5353 or udp port 9' >/dev/null 2>&1 & sleep 3; fi
	limit 120 xcrun simctl launch --stdout="$PWD/app.log" --stderr="$PWD/app.err" "$id" com.derekdefense.duolight -stage "$stage" ${shade:+-shade "$shade"} ${pictures:+-pictures YES} || { say "couldn't open $wanted"; continue; }
	[[ $stage == checks ]] && sleep 45 || sleep 12
	say "opened $wanted"
	n=1; for s in $screens; do picture "$id" "$s" "$name-$n"; n=$((n + 1)); done
	grep -E 'CHECK|SCREEN|ASKING|Fatal|error' app.log app.err | cut -c1-300 | head -20
	if [[ $stage == asleep ]]; then # what went out meanwhile, and what is said when the PC stays asleep
		sleep 40; sudo pkill -INT -x tcpdump; sleep 2; python3 tools/read_wake.py wake.pcap 02:00:5E:12:34:56
		n=1; for s in $screens; do picture "$id" "$s" "$name-later-$n"; n=$((n + 1)); done
	fi
	if [[ $stage == wear ]]; then # the icon on the Home Screen
		limit 60 xcrun simctl terminate "$id" com.derekdefense.duolight >/dev/null 2>&1; sleep 4
		n=1; for s in $screens; do picture "$id" "$s" "$name-icon-$n"; n=$((n + 1)); done
	fi
done
xcrun simctl shutdown "$id"
}
IFS=, read -ra all <<<"$devices"
for one in "${all[@]}"; do photograph "$(xargs <<<"$one")" "$@"; done
crash=$(ls -t ~/Library/Logs/DiagnosticReports/DuoLight* 2>/dev/null | head -1)
[[ -z $crash ]] || { say "it crashed"; head -c 6000 "$crash"; }
true
