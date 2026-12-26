#!/bin/bash
# Draws the icons with Apple's own tool, then changes the icon on the simulated Home Screen.
cd "$(dirname "$0")/.."; dev=$(xcode-select -p)
say() { echo "[${SECONDS}s] $*"; }
send() { base64 -i "$1" | fold -w 400 | sed "s/^/PICTURE $2 /"; say "picture $2"; }
# Xcode has two programs of this name. The one that draws is inside Icon Composer.
find "$dev/.." -name ictool 2>/dev/null; tool=$(find "$dev/../Applications" -path '*Icon Composer.app*' -name ictool 2>/dev/null | head -1); say "tool: $tool"
draw() { # icon, name, platform, look, size
	"$tool" "$PWD/$1" --export-image --output-file "$PWD/$2.png" --platform $3 --rendition $4 --width $5 --height $5 --scale 1 2>&1 | head -5
	[[ -f $2.png ]] && send "$2.png" "$2" || say "no $2"
}
for icon in App/*.icon; do name=$(basename "$icon" .icon); draw "$icon" "Light-$name-Default" iOS Default 512; draw "$icon" "Light-$name-Dark" iOS Dark 256; done
for look in TintedLight TintedDark ClearLight ClearDark; do draw App/AppIcon.icon "Light-AppIcon-$look" iOS $look 256; done
draw trial/DuoShine.icon Shine iOS Default 512; draw trial/DuoShine.icon Shine-Dark iOS Dark 256
for icon in trial/loader/*.icon; do name=$(basename "$icon" .icon); draw "$icon" "Dock-$name" macOS Default 512; draw "$icon" "Dock-$name-Dark" macOS Dark 512; done
[[ $1 != draw ]] || exit 0
id=$(xcrun simctl list devices available | grep 'iPhone Duo' | grep -oE '[0-9A-F-]{36}' | tail -1); xcrun simctl boot "$id" &
xcodebuild -project DuoLight.xcodeproj -scheme DuoLight -configuration Release -destination 'generic/platform=iOS Simulator' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build >build.log 2>&1; say "build $?"
grep -E 'error: |[Ii]con' build.log | grep -vi appintents | grep -v 'builtin-\|^ *cd\|CompileAsset' | cut -c1-300 | sort -u | head -30
app=build/Build/Products/Release-iphonesimulator/DuoLight.app; ls "$app" | grep -iE 'icon|car'; /usr/libexec/PlistBuddy -c "Print :CFBundleIcons" "$app/Info.plist"
xcrun simctl bootstatus "$id" >/dev/null; xcrun simctl install "$id" "$app"
screens=$(xcrun simctl io "$id" enumerate | awk '/UUID:/ {id = $2} /Display class: 0/ {print id}')
shoot() { n=1; for s in $screens; do xcrun simctl io "$id" screenshot --display="$s" home.png >/dev/null 2>&1; sips -s format jpeg -s formatOptions 80 -Z 1500 home.png --out home.jpg >/dev/null; send home.jpg "$1-$n"; n=$((n+1)); done; }
xcrun simctl ui "$id" appearance light; sleep 5
for shade in sunset violet dusk; do
	xcrun simctl launch --stdout="$PWD/app.log" --stderr="$PWD/app.err" "$id" com.derekdefense.duolight -stage wear -shade $shade; sleep 9; [[ $shade == violet ]] && shoot "wear-$shade"
	xcrun simctl terminate "$id" com.derekdefense.duolight; sleep 5; shoot "home-$shade-light"
	xcrun simctl ui "$id" appearance dark; sleep 6; shoot "home-$shade-dark"; xcrun simctl ui "$id" appearance light; sleep 3
	cat app.err | cut -c1-200 | head -5
done
true
