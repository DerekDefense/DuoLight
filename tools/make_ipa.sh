#!/bin/bash
# Builds DuoLight.ipa for real iPhones and iPads. It is unsigned: whoever installs it signs it with their own Apple account,
# as DuoLoader does. Runs on a Mac with Xcode 27.1. Version and build number are the project's.
set -euo pipefail
cd "$(dirname "$0")/.."
project() { grep -oE "$1 = [^;]+" DuoLight.xcodeproj/project.pbxproj | sort -u | sed 's/.* = //' | tr -d '"'; }
version=$(project MARKETING_VERSION) prerelease=$(project PRERELEASE) number=$(project CURRENT_PROJECT_VERSION) bad=
xcodebuild -version
xcodebuild -project DuoLight.xcodeproj -scheme DuoLight -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build \
	CODE_SIGNING_ALLOWED=NO build >build.log 2>&1 ||
	{ grep -A6 'error: ' build.log | cut -c1-300 | head -100; tail -5 build.log; exit 1; }
grep 'warning: ' build.log | grep -vE 'appintents|Kit/Sources/(CEngine|PyroWave)' | sort -u | cut -c1-300 | head -40 || true
app=build/Build/Products/Release-iphoneos/DuoLight.app

# What must be true of it before anybody gets it
is() { [[ $2 == "$3" ]] && echo "ok   $1: $2" || { echo "BAD  $1: '$2' instead of '$3'"; bad=1; }; }
says() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Info.plist"; }
is "identifier" "$(says CFBundleIdentifier)" com.derekdefense.duolight
is "version" "$(says CFBundleShortVersionString)" "$version"
is "whole number" "$(says DuoLightNumber)" "$version$prerelease"
is "build" "$(says CFBundleVersion)" "$number"
is "made for" "$(says CFBundleSupportedPlatforms:0)" iPhoneOS
is "needs iOS" "$(says MinimumOSVersion)" 27.1
is "iPhone and iPad" "$(says UIDeviceFamily:0) $(says UIDeviceFamily:1)" "1 2"
is "processor" "$(lipo -archs "$app/DuoLight")" arm64
is "licence texts" "$(find "$app" -name 'Licence-*.txt' | wc -l | tr -d ' ')" "$(find App/Licences -name 'Licence-*.txt' | wc -l | tr -d ' ')"
is "links, someone's signature or profile inside" "$(find "$app" -type l -o -name embedded.mobileprovision -o -name _CodeSignature | wc -l | tr -d ' ')" 0
is "libraries that aren't Apple's or its own" "$(otool -L "$app/DuoLight" | tail -n +2 | awk '{print $1}' | grep -vcE '^(/System/Library/|/usr/lib/)' || true)" 0
[[ -z $bad ]] || { otool -L "$app/DuoLight"; exit 1; }

rm -rf Payload DuoLight.ipa; mkdir Payload; cp -R "$app" Payload/
zip -qryX DuoLight.ipa Payload; rm -rf Payload
unzip -l DuoLight.ipa | cut -c1-120; ls -l DuoLight.ipa; shasum -a 256 DuoLight.ipa
