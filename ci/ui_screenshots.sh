#!/bin/bash
# Visual gate: runs GhostLaneUITests on a 6.1-inch iPhone simulator, saves PNG screenshots and the .xcresult.
# Used by the "ios-ui-screenshots" workflow in codemagic.yaml. Also runnable on any Mac:  ./ci/ui_screenshots.sh
# No signing (simulator build, CODE_SIGNING_ALLOWED=NO) and nothing is uploaded anywhere.
set -euo pipefail

cd "$(dirname "$0")/.."

PROJECT="GhostLane.xcodeproj"
SCHEME="GhostLaneUITests"
DERIVED="build/DerivedData"
RESULT="build/UITestResults.xcresult"
SHOTS="build/screenshots"

xcodebuild -version

# Regenerate the project from project.yml with XcodeGen when asked (default on in the workflow). The checked-in
# project (tools/generate_xcodeproj.py) has the same GhostLaneUITests target and scheme.
if [ "${USE_XCODEGEN:-0}" = "1" ]; then
  command -v xcodegen >/dev/null 2>&1 || brew install xcodegen
  xcodegen generate --spec project.yml
fi
xcodebuild -list -project "$PROJECT"

UDID="$(python3 ci/pick_simulator.py --six-one)"
echo "Simulator UDID: $UDID"
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b || true
# Grant When In Use location up front so no permission alert covers the screens (the app also skips its launch
# prompt under -uitest-demo). Best effort: older simctl may not know the service name.
xcrun simctl privacy "$UDID" grant location com.ghostlane.mini || true
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState charged --batteryLevel 100 || true

rm -rf "$RESULT" "$SHOTS"
mkdir -p "$SHOTS"
ABS_SHOTS="$(cd "$SHOTS" && pwd)"

set +e
# TEST_RUNNER_ variables reach the UI-test runner without the prefix (SCREENSHOT_DIR).
TEST_RUNNER_SCREENSHOT_DIR="$ABS_SHOTS" xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -sdk iphonesimulator \
  -destination "id=$UDID" \
  -derivedDataPath "$DERIVED" \
  -resultBundlePath "$RESULT" \
  -only-testing:GhostLaneUITests \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= \
  test
STATUS=$?
set -e

# Also export the XCTAttachment screenshots from the result bundle (Xcode 16+), in case the runner could not
# write to the host folder. Best effort; the test status decides pass/fail.
if [ -d "$RESULT" ]; then
  mkdir -p "$SHOTS/from-xcresult"
  xcrun xcresulttool export attachments --path "$RESULT" --output-path "$SHOTS/from-xcresult" || \
    echo "xcresulttool export attachments not available on this Xcode; PNGs from the test runner only."
fi

echo "=== Screenshots ==="
find "$SHOTS" -name '*.png' -print | sort || true
cd build && zip -qr screenshots.zip screenshots && cd ..

exit $STATUS
