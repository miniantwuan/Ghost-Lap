#!/bin/bash
# Builds GhostLane for the iOS Simulator (no code signing) and runs the unit tests.
# Used by the "simulator-build" workflow in codemagic.yaml. Also runnable on any Mac:  ./ci/simulator_build_and_test.sh
set -euo pipefail

cd "$(dirname "$0")/.."

PROJECT="GhostLane.xcodeproj"
SCHEME="GhostLane"
DERIVED="build/DerivedData"

xcodebuild -version

# Optional: regenerate the Xcode project from project.yml instead of using the checked-in one.
# Off by default (the checked-in GhostLane.xcodeproj is the primary project). Turn on with USE_XCODEGEN=1.
if [ "${USE_XCODEGEN:-0}" = "1" ]; then
  command -v xcodegen >/dev/null 2>&1 || brew install xcodegen
  xcodegen generate --spec project.yml
fi

echo "=== project and scheme check ==="
xcodebuild -list -project "$PROJECT"

COMMON=(
  -project "$PROJECT"
  -scheme "$SCHEME"
  -sdk iphonesimulator
  -derivedDataPath "$DERIVED"
  CODE_SIGNING_ALLOWED=NO
  CODE_SIGNING_REQUIRED=NO
  CODE_SIGN_IDENTITY=
)

# Step 1: compile only. A generic simulator destination needs no booted simulator, so this step
# answers "does it compile?" even if the image has no iPhone simulator runtime installed.
echo "=== xcodebuild build (generic iOS Simulator destination) ==="
xcodebuild "${COMMON[@]}" -destination "generic/platform=iOS Simulator" build

APP="$DERIVED/Build/Products/Debug-iphonesimulator/GhostLane.app"
test -d "$APP" && echo "Built: $APP"

# Step 2: run the unit tests on a real simulator.
UDID="$(python3 ci/pick_simulator.py)"
echo "Simulator UDID: $UDID"
xcrun simctl boot "$UDID" || true

echo "=== xcodebuild test ==="
rm -rf build/TestResults.xcresult
xcodebuild "${COMMON[@]}" -destination "id=$UDID" -resultBundlePath build/TestResults.xcresult test
