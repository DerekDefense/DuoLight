#!/bin/bash
# Runs on a GitHub Mac: builds the trial app, opens it on simulators and leaves everything worth seeing in $1.
set -uo pipefail
cd "$(dirname "$0")/.."
out=$1; mkdir -p "$out"; began=$SECONDS
say() { echo "[$((SECONDS - began))s] $*" | tee -a "$out/summary.txt"; }
app=com.derekdefense.duolight

find_sim() { # newest installed simulator with this name
	xcrun simctl list devices available -j | python3 -c '
import json, sys
found = [(k, d["udid"]) for k, v in json.load(sys.stdin)["devices"].items() for d in v if d["name"] == sys.argv[1]]
found.sort(key=lambda f: [int(n) for n in f[0].split("iOS-")[-1].split("-") if n.isdigit()])
print(found[-1][1] if found else "")' "$1"
}

xcodebuild -version | tee -a "$out/summary.txt"
names=("iPhone Duo" "iPad Pro 13-inch (M5)")
for name in "${names[@]}"; do
	id=$(find_sim "$name"); say "simulator: $name ${id:-missing}"
	[[ -n $id ]] && (xcrun simctl boot "$id" &)
done

# What the cloud can't look up: Apple's own definitions, and what the simulator tool can do.
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
ref=$out/reference; mkdir -p "$ref"
xcrun simctl help >"$ref/simctl.txt" 2>&1
for c in io ui; do xcrun simctl help $c >"$ref/simctl-$c.txt" 2>&1; done
find "$sdk/System/Library/Frameworks/SwiftUI.framework" "$sdk/System/Library/Frameworks/SwiftUICore.framework" -name 'arm64*.swiftinterface' 2>/dev/null |
	xargs grep -h -A14 -E 'ArrangementView|[rR]eservedRegion|Hinge|glassEffect\(' >"$ref/swiftui.txt" 2>/dev/null
grep -rl -E 'UIHinge|ReservedRegion|UIArrangement' "$sdk/System/Library/Frameworks/UIKit.framework/Headers" 2>/dev/null |
	while read -r h; do echo "// ===== $(basename "$h")"; cat "$h"; done >"$ref/uikit.txt"

xcodebuild -project DuoLight.xcodeproj -scheme DuoLight -configuration Debug -sdk iphonesimulator \
	-destination 'generic/platform=iOS Simulator' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build >"$out/build.log" 2>&1
code=$?; say "build exit $code"
grep -E '(error|warning):' "$out/build.log" | sort -u | tee -a "$out/summary.txt"
[[ $code == 0 ]] || exit $code

result=0
for name in "${names[@]}"; do
	id=$(find_sim "$name"); [[ -n $id ]] || { result=1; continue; }
	short=$(tr -cs 'A-Za-z0-9' '-' <<<"$name" | sed 's/-$//')
	xcrun simctl bootstatus "$id" >/dev/null 2>&1; say "$name is on"
	xcrun simctl io "$id" enumerate >"$ref/displays-$short.txt" 2>&1
	xcrun simctl install "$id" build/Build/Products/Debug-iphonesimulator/DuoLight.app || result=1
	xcrun simctl launch --terminate-running-process --stdout="$PWD/$short.log" --stderr="$PWD/$short.err" "$id" $app || result=1
	sleep 12
	xcrun simctl io "$id" screenshot "$out/$short-1.png" 2>&1 | tail -1
	sleep 2
	xcrun simctl io "$id" screenshot "$out/$short-2.png" 2>&1 | tail -1
	cat "$short.log" >"$out/$short.log" 2>/dev/null; tail -40 "$short.err" >>"$out/$short.log" 2>/dev/null
	say "$name: $(grep -h DUOLIGHT "$out/$short.log" | tail -2 | tr '\n' ' ')"
done
say done
exit $result
