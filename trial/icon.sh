#!/bin/bash
# Draws the icons with Apple's own tool, in each of the Home Screen's looks, then photographs the simulated Home Screen.
cd "$(dirname "$0")/.."; dev=$(xcode-select -p)
say() { echo "[${SECONDS}s] $*"; }
send() { base64 -i "$1" | fold -w 400 | sed "s/^/PICTURE $2 /"; say "picture $2"; }
tool=$(find "$dev/.." -name ictool -type f 2>/dev/null | head -1); say "tool: $tool"
"$tool" --help 2>&1 | head -40
for icon in App/AppIcon.icon trial/DuoShine.icon; do
	name=$([[ $icon == App* ]] && echo DuoLight || echo DuoShine)
	for look in Default Dark TintedLight TintedDark ClearLight; do
		"$tool" "$PWD/$icon" --export-image --output-file "$PWD/$name-$look.png" --platform iOS --rendition $look --width 512 --height 512 --scale 1 2>&1 | head -5
		[[ -f $name-$look.png ]] && send "$name-$look.png" "$name-$look"
	done
done
id=$(xcrun simctl list devices available | grep 'iPhone Duo' | grep -oE '[0-9A-F-]{36}' | tail -1); xcrun simctl boot "$id" &
xcodebuild -project DuoLight.xcodeproj -scheme DuoLight -configuration Release -destination 'generic/platform=iOS Simulator' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build >build.log 2>&1; say "build $?"
grep -E 'error: |icon' build.log | grep -vi appintents | cut -c1-300 | sort -u | head -20
app=build/Build/Products/Release-iphonesimulator/DuoLight.app; ls "$app" | grep -iE 'icon|car'; /usr/libexec/PlistBuddy -c "Print :CFBundleIcons" "$app/Info.plist"
xcrun simctl bootstatus "$id" >/dev/null; xcrun simctl install "$id" "$app"
screens=$(xcrun simctl io "$id" enumerate | awk '/UUID:/ {id = $2} /Display class: 0/ {print id}')
for look in light dark; do
	xcrun simctl ui "$id" appearance $look; sleep 12
	xcrun simctl launch "$id" com.apple.Preferences >/dev/null; sleep 4; xcrun simctl terminate "$id" com.apple.Preferences; sleep 5
	n=1; for s in $screens; do xcrun simctl io "$id" screenshot --display="$s" home.png >/dev/null 2>&1; sips -s format jpeg -s formatOptions 80 -Z 1600 home.png --out home.jpg >/dev/null; send home.jpg "home-$look-$n"; n=$((n+1)); done
done
true
