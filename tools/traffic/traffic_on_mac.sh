#!/bin/bash
# Runs on a GitHub Mac: records every connection of the whole machine while DuoLight is used in a simulator (Walk/Walk.swift),
# then says who talked to whom (read_traffic.py).   traffic_on_mac.sh "DEVICE"
# The test PC is Sunshine's own Mac version on the same Mac. DuoShine's side is recorded on Linux, in its own repository. Three witnesses that don't depend on each other: the packets, with
# the process each belongs to (tcpdump); the app's open sockets, looked at all the time (lsof); and the Mac's name service,
# through which every program there looks up names.
set -uo pipefail
cd "$(dirname "$0")/../.."
say() { echo "[${SECONDS}s] $*"; }
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
device=$1
w=/tmp/duolight-walk t=$PWD/traffic; rm -rf $w; mkdir -p $w "$t"
[[ $device != *Duo* ]] || touch $w/folds
part() { printf '%s\t%s\n' "$(perl -MTime::HiRes=time -e 'printf "%.3f", time')" "$1" >>$w/parts; say "PART $1"; }

# --- the test PC
# Its tray icon stays off: Sunshine ended when it wanted to announce a pairing there. It sends no sound: the Mac would ask for
# permission to record it, and Sunshine hangs until somebody answers. Little picture, so that the Mac has time to record. Its display must not fall asleep: Sunshine on a Mac waits for the first picture without end.
sudo pmset -a displaysleep 0 sleep 0 2>/dev/null; defaults -currentHost write com.apple.screensaver idleTime 0; caffeinate -disu -t 7200 & awake=$!
sunshine=v2026.516.143833 sum=ab31ad716117b913c6aab104268e820595c0baf89b319fd3b75d34c9ae8ddd1e
curl -fsSL -o pc.dmg "https://github.com/LizardByte/Sunshine/releases/download/$sunshine/Sunshine-macOS-arm64.dmg" && echo "$sum  pc.dmg" | shasum -a 256 -c || exit 1
# The image shows its licence, the GPL, and wants to hear yes.
yes 2>/dev/null | PAGER=cat hdiutil attach -nobrowse -readonly -mountpoint /tmp/pc-image pc.dmg >/dev/null 2>&1; [[ -d /tmp/pc-image/Sunshine.app ]] || { echo "The PC's image doesn't open"; exit 1; }
cp -R /tmp/pc-image/Sunshine.app /tmp/Sunshine.app && hdiutil detach /tmp/pc-image >/dev/null
xattr -cr /tmp/Sunshine.app; mkdir -p /tmp/pc
printf '%s\n' 'sunshine_name = Test PC' 'encoder = software' 'upnp = disabled' 'system_tray = disabled' 'stream_audio = disabled' 'sw_preset = ultrafast' 'max_bitrate = 8000' 'origin_web_ui_allowed = pc' 'min_log_level = 1' 'file_state = /tmp/pc/state.json' 'credentials_file = /tmp/pc/state.json' 'log_path = /tmp/pc/sunshine.log' >/tmp/pc/sunshine.conf
pc=$(ls /tmp/Sunshine.app/Contents/MacOS/* | head -1)
"$pc" /tmp/pc/sunshine.conf --creds trial trial >/tmp/pc/creds.log 2>&1
# Something that moves on its screen
cat >/tmp/pc/moving.swift <<'S'
import AppKit
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
let window = NSWindow(contentRect: NSScreen.main!.frame, styleMask: .borderless, backing: .buffered, defer: false)
let view = NSView(frame: window.frame); view.wantsLayer = true; window.contentView = view; window.level = .floating
let ball = CALayer(); ball.backgroundColor = NSColor.orange.cgColor; ball.frame = CGRect(x: 0, y: 200, width: 220, height: 220); view.layer!.addSublayer(ball)
view.layer!.backgroundColor = NSColor(red: 0.1, green: 0.2, blue: 0.4, alpha: 1).cgColor
window.orderFrontRegardless(); var x = 0.0
Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { _ in x += 12; CATransaction.setDisableActions(true); ball.frame.origin.x = x.truncatingRemainder(dividingBy: 1200) }
app.run()
S
swiftc -o /tmp/pc/moving /tmp/pc/moving.swift 2>&1 | grep error; /tmp/pc/moving >/dev/null 2>&1 & moving=$!

# It runs from here on, and has to answer before the long build begins.
"$pc" /tmp/pc/sunshine.conf >/tmp/pc/out.log 2>&1 & host=$!
for _ in {1..90}; do curl -sk -o /dev/null https://127.0.0.1:47990 && up=1 && break; sleep 0.5; done
[[ -n ${up:-} ]] || { echo "The test PC doesn't start:"; tail -30 /tmp/pc/out.log | cut -c1-250; exit 1; }
curl -sS -m 5 http://127.0.0.1:47989/serverinfo | tr -d '\n' | grep -oE '<(hostname|DuoShine|state)>[^<]*' | tr '\n' ' ' | tee "$t/pc"; echo

# --- the app and the walk, built for the simulator. Signed for this Mac only, because the app keeps its key in the Keychain.
id=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
all = {r: d["udid"] for r, ds in json.load(sys.stdin)["devices"].items() for d in ds if d["name"] == sys.argv[1]}
print(next((u for r, u in all.items() if r.endswith("iOS-27-1")), list(all.values())[-1]))' "$device")   # the system the app is made for
xcrun simctl boot "$id" &
for p in "DuoLight.xcodeproj DuoLight Release build" "tools/traffic/Walk.xcodeproj Walk Debug build-for-testing"; do
	set -- $p
	xcodebuild -project "$1" -scheme "$2" -configuration "$3" -destination "platform=iOS Simulator,id=$id" -derivedDataPath build "$4" >"$t/build-$2.log" 2>&1 ||
		{ echo "$2 doesn't build:"; grep -E 'error' -A4 "$t/build-$2.log" | cut -c1-300 | head -60; exit 1; }
	say "$2 is built"
done
limit 400 xcrun simctl bootstatus "$id" >/dev/null; say "$device is on"
if [[ -f $w/folds ]]; then
	commit=c6ff3e961a9858fb061907448e702d7d1617dc4a   # as in tools/fold_on_mac.sh
	git clone -q https://github.com/skarol/duoctl "$RUNNER_TEMP/duoctl" && git -C "$RUNNER_TEMP/duoctl" checkout -q $commit || exit 1
	export DUOCTL_UDID=$id
fi
duo() { limit 90 python3 "$RUNNER_TEMP/duoctl/skills/duoctl/scripts/duoctl" "$@" 2>&1 | tr -d '\n ' | cut -c1-300; }

# --- the witnesses
sudo log config --mode "level:debug" --subsystem com.apple.mDNSResponder 2>/dev/null
sudo sysctl -w debug.bpf_maxbufsize=268435456 >/dev/null # or the recorder misses packets when the Mac is busy
sudo nice -n -20 tcpdump -i pktap,all -nn -s 512 -B 262144 -w "$t/packets.pcapng" >>"$t/tcpdump.log" 2>&1 & sleep 3
# Every few seconds it says how many packets it has missed so far.
( while sleep 4; do echo "@ $(date +%s)" >>"$t/tcpdump.log"; sudo pkill -INFO -x tcpdump; done ) & witness3=$!
( while :; do ps -axo pid=,comm= | grep -vE '[ /](ps|sleep|lsof|pgrep|grep|awk|tr)$'; sleep 2; done | awk '!seen[$0]++ {print; fflush()}' >"$t/processes" ) & witness1=$!
( while :; do p=$(pgrep -x DuoLight | tr '\n' ',') ; [[ -z $p ]] || lsof -nP -i -a -p "${p%,}" 2>/dev/null | awk 'NR > 1 {print $8, $9, $10}'; sleep 0.5; done | awk '!seen[$0]++ {print; fflush()}' >"$t/sockets" ) & witness2=$!
ipconfig getifaddr en0 >$w/address
ifconfig | awk '$1 == "inet" || $1 == "inet6" {sub(/%.*/, "", $2); print $2}' >"$t/own-addresses"
begun=$(date '+%Y-%m-%d %H:%M:%S')

part "before the app"; sleep 40
# A busy Mac can keep Sunshine from answering for a while.
answers() { for try in 1 2 3 4 5 6; do curl -sk -m 5 -o /dev/null https://127.0.0.1:47990 && curl -s -m 5 -o /dev/null http://127.0.0.1:47989/serverinfo && return; say "the test PC doesn't answer yet"; sleep 5; done; return 1; }
answers || { echo "The test PC no longer answers:"; tail -20 /tmp/pc/sunshine.log | cut -c1-200; exit 1; }
limit 6 dns-sd -B _nvstream._tcp local. | tail -3 # what everyone on the network can see
xcrun simctl install "$id" build/Build/Products/Release-iphonesimulator/DuoLight.app || exit 1

picture() {
	if [[ -f $w/folds ]]; then duo screenshot "$t/$1.png" >/dev/null; else limit 60 xcrun simctl io "$id" screenshot "$t/$1.png" >/dev/null 2>&1; fi
	sips -s format jpeg -s formatOptions 60 -Z 1100 "$t/$1.png" --out "$t/$1.jpg" >/dev/null 2>&1 && base64 -i "$t/$1.jpg" | fold -w 400 | sed "s/^/PICTURE walk-$1 /"
}
helper() { # does what the walk asks for
	local n what done=0
	while :; do
		while IFS=$'\t' read -r n what; do
			((n > done)) || continue
			case $what in
			"pin "*) # DuoShine wants to know which of the waiting devices is meant; Sunshine of May takes the only one
				who=$(curl -sk -u trial:trial https://127.0.0.1:47990/api/pin | python3 -c 'import json, sys; print(json.load(sys.stdin)["pairings"][0]["id"])' 2>/dev/null)
				curl -sSk -u trial:trial -H 'Content-Type: application/json' -d "{\"pin\":\"${what#pin }\",\"name\":\"walk\",\"pairing_id\":\"$who\"}" https://127.0.0.1:47990/api/pin; echo ;;
			"fold "*) duo ${what#fold }; echo ;;
			"picture "*) picture "${what#picture }"; xcrun simctl spawn "$id" true 2>/dev/null ;;
			esac
			done=$n; touch "$w/done.$n"; say "did: ${what%% *} ${what##* }"
		done < <(cat $w/asks 2>/dev/null)
		[[ -f $w/end ]] && return
		sleep 0.3
	done
}
helper & helping=$!
limit 2100 xcodebuild -project tools/traffic/Walk.xcodeproj -scheme Walk -destination "platform=iOS Simulator,id=$id" -derivedDataPath build test-without-building >"$t/walk.log" 2>&1
walked=$?; touch $w/end; wait $helping
grep -E '^(PART|DIAL|MISSED|ALERT)|error:|Test Case|\*\*' "$t/walk.log" | cut -c1-300
say "the walk ended with $walked"

# The recorder is proved by something that must show up in it: an ordinary web page in the simulator's own browser.
part "a web page in Safari"; xcrun simctl openurl "$id" https://example.com/; sleep 25; picture safari
part "end"
sudo killall -INFO mDNSResponder; sleep 3
sudo pkill -INT tcpdump; sleep 4
kill $witness1 $witness2 $witness3 $host $moving $awake 2>/dev/null
sudo log show --start "$begun" --info --debug --style compact --predicate 'process == "mDNSResponder"' 2>/dev/null >"$t/names-raw"
grep -E 'START|client pid|\]\(' "$t/names-raw" >"$t/names"
tail -4 "$t/tcpdump.log"; cp $w/parts "$t/parts"; cp $w/missed "$t/missed" 2>/dev/null
sudo tcpdump -nn -tt -k NPDI -r "$t/packets.pcapng" 2>/dev/null >"$t/packets"
say "$(wc -l <"$t/packets") packets, $(wc -l <"$t/names") lines about names"
echo "--- what the raw recordings look like"
for f in packets names processes sockets; do echo "== $f"; grep -E 'DuoLight|WebKit' "$t/$f" | head -12 | cut -c1-330; [[ $f != sockets ]] || head -20 "$t/$f"; done
echo "--- the PC's own words"; grep -aiE 'CLIENT|error|fatal|encoder|stream' /tmp/pc/sunshine.log | cut -c1-160 | tail -30
python3 -I tools/traffic/read_traffic.py "$t" "$device" "$walked"
code=$?
crash=$(ls -t ~/Library/Logs/DiagnosticReports/DuoLight* 2>/dev/null | head -1)
[[ -z $crash ]] || { say "it crashed"; head -c 5000 "$crash"; code=1; }
exit $code
