#!/bin/bash
# Builds GhostLane for the iOS Simulator (no code signing) and runs the unit tests.
# Used by the "simulator-build" workflow in codemagic.yaml. Also runnable on any Mac:  ./ci/simulator_build_and_test.sh
set -euo pipefail

cd "$(dirname "$0")/.."

PROJECT="GhostLane.xcodeproj"
SCHEME="GhostLane"
DERIVED="build/DerivedData"

xcodebuild -version
UDID="$(python3 ci/pick_simulator.py)"
echo "Simulator UDID: $UDID"
xcrun simctl boot "$UDID" || true

COMMON=(
  -project "$PROJECT"
  -scheme "$SCHEME"
  -sdk iphonesimulator
  -destination "id=$UDID"
  -derivedDataPath "$DERIVED"
  CODE_SIGNING_ALLOWED=NO
  CODE_SIGNING_REQUIRED=NO
  CODE_SIGN_IDENTITY=
)

echo "=== xcodebuild build ==="
xcodebuild "${COMMON[@]}" build

echo "=== xcodebuild test ==="
rm -rf build/TestResults.xcresult
xcodebuild "${COMMON[@]}" -resultBundlePath build/TestResults.xcresult test

APP="$DERIVED/Build/Products/Debug-iphonesimulator/GhostLane.app"
test -d "$APP" && echo "Built: $APP"
