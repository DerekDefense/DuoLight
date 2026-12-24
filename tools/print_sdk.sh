#!/bin/bash
# Runs on a GitHub Mac: prints Apple's own definitions of the interfaces named below, so they can be read in the job's log.
set -uo pipefail
xcodebuild -version
SDK=$(xcrun --sdk iphoneos --show-sdk-path); F=$SDK/System/Library/Frameworks
ls "$SDK/usr/include/expat.h" "$SDK/usr/lib/libexpat.tbd" "$SDK/usr/lib/libz.tbd"
iface() { ls "$1"/Modules/*.swiftmodule/arm64e-apple-ios.swiftinterface "$1"/Modules/*.swiftmodule/arm64-apple-ios.swiftinterface 2>/dev/null | head -1; }
SW=$(iface "$F/SwiftUI.framework"); SC=$(iface "$F/SwiftUICore.framework"); UK=$(iface "$F/UIKit.framework")
for f in "$SW" "$SC" "$UK"; do
	echo "=== $f"
	grep -nE -i 'hinge|arrangementview|reservedregion|posture|fold(ed|ing|able)' "$f" | cut -c1-240 | head -120
done
for word in ArrangementView reservedRegions UIHingeInteraction; do
	for f in "$SW" "$SC" "$UK"; do
		n=$(grep -n -m1 "$word" "$f" | cut -d: -f1); [[ -n $n ]] || continue
		echo "=== $word in $f"; sed -n "$((n > 6 ? n - 6 : 1)),$((n + 70))p" "$f" | cut -c1-260
	done
done
echo "=== headers"
grep -rlEi 'hinge|reservedRegion|posture' "$F"/{UIKit,CoreMotion,QuartzCore,GameController,AVKit}.framework/Headers 2>/dev/null | while read -r h; do echo "--- $h"; cat "$h" | grep -vE '^//' | head -170; done
echo "=== glass"
grep -nE 'func glassEffect|struct Glass|GlassEffectContainer|glassEffectID|GlassButtonStyle|GlassProminent|scrollEdgeEffect|backgroundExtensionEffect' "$SW" "$SC" | cut -c1-300 | sort -u | head -50
echo "=== metal"; grep -nE 'presentsWithTransaction|wantsExtendedDynamicRange|EDRMetadata|displaySync|maximumDrawable|residency' "$F"/QuartzCore.framework/Headers/CAMetalLayer.h
cat "$F"/QuartzCore.framework/Headers/CAMetalDisplayLink.h | grep -v '^ \*' | head -90
echo "=== controllers"; grep -nE '@interface|@property.*(light|haptics|battery|adaptive|touchpad|motion)' "$F"/GameController.framework/Headers/{GCController,GCDualSenseAdaptiveTrigger,GCDualSenseGamepad,GCDeviceLight,GCMotion}.h | cut -c1-260
grep -rn 'preferredSystemGestureState\|GCEventInteraction' "$F"/GameController.framework/Headers | cut -c1-260 | head
echo "=== simulators"; xcrun simctl list devices available | grep -E 'Duo|iPad Pro'
xcrun simctl help 2>&1 | tail -70; xcrun simctl help ui; xcrun simctl help io
ls "$(xcode-select -p)"/../SharedFrameworks "$(xcode-select -p)"/Library/PrivateFrameworks 2>/dev/null | grep -iE 'sim|hinge|device' 
