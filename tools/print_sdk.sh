#!/bin/bash
# Runs on a GitHub Mac: prints Apple's own definitions of the interfaces named below, so they can be read in the job's log.
set -uo pipefail
F=$(xcrun --sdk iphoneos --show-sdk-path)/System/Library/Frameworks
SC=$F/SwiftUICore.framework/Modules/SwiftUICore.swiftmodule/arm64e-apple-ios.swiftinterface
UK=$F/UIKit.framework/Modules/UIKit.swiftmodule/arm64e-apple-ios.swiftinterface
grep -n -A22 'struct ReservedRegion' "$SC" "$UK" | cut -d: -f2- | cut -c1-200
grep -vE '^ \*|^//' "$F"/GameController.framework/Headers/GCDualSenseAdaptiveTrigger.h | grep -E 'SWIFT|^-|struct|float' 
cat "$F"/UIKit.framework/Headers/UIHingeInteraction.h 2>/dev/null
xcrun simctl help ui; xcrun simctl io help 2>&1 | head -5
true
echo "=== anything that folds the simulator"
D=$(xcode-select -p)
for f in /Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/CoreSimulator "$D"/Library/PrivateFrameworks/SimulatorKit.framework/Versions/A/SimulatorKit "$D"/Applications/Simulator.app/Contents/MacOS/Simulator; do
	echo "--- $f"; strings -a "$f" 2>/dev/null | grep -iE 'hinge|unfold|posture|foldstate|foldable' | sort -u | head -40
done
xcrun simctl list devicetypes | grep -i duo; find "$D/../.." /Library/Developer -maxdepth 9 -iname '*duo*' 2>/dev/null | head
true
