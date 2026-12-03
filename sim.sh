#!/bin/zsh -l
# Build, install and launch orbit on a simulator, then take a screenshot.  sim.sh <out.png> [launch args...]
set -e
cd ~/Developer/orbit
OUT=$1; shift
DEV="iPhone 17"
xcodegen generate --quiet
xcodebuild -project Orbit.xcodeproj -scheme Orbit -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO build 2>&1 | grep -E "error:|BUILD FAILED" | grep -v "^ " && exit 1
xcrun simctl boot "$DEV" 2>/dev/null || true
xcrun simctl bootstatus "$DEV" -b >/dev/null
xcrun simctl terminate "$DEV" dev.cobanov.orbit 2>/dev/null || true
xcrun simctl install "$DEV" build/dd/Build/Products/Debug-iphonesimulator/Orbit.app
xcrun simctl launch "$DEV" dev.cobanov.orbit "$@" >/dev/null
sleep ${WAIT:-6}
xcrun simctl io "$DEV" screenshot "$OUT" >/dev/null 2>&1
echo shot
