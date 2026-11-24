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
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState charged --batteryLevel 100 || true

rm -rf "$RESULT" "$SHOTS"
mkdir -p "$SHOTS"
ABS_SHOTS="$(cd "$SHOTS" && pwd)"

COMMON=(
  -project "$PROJECT"
  -scheme "$SCHEME"
  -sdk iphonesimulator
  -destination "id=$UDID"
  -derivedDataPath "$DERIVED"
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=
)

# 1. Build the app and the UI-test bundle first (no signing), so the app can be installed and given its location
#    grant BEFORE any test launches it. (Granting before the app is installed silently does nothing.)
xcodebuild "${COMMON[@]}" build-for-testing

APP="$(find "$DERIVED/Build/Products" -maxdepth 2 -name 'GhostLane.app' -path '*iphonesimulator*' | head -n 1)"
echo "App under test: ${APP:-<not found>}"
if [ -n "$APP" ]; then
  xcrun simctl install "$UDID" "$APP"
  # When In Use ("location"), never Always. The demo launch (-uitest-demo, DEBUG only) also hides the Allow
  # location card and the app skips its launch prompt, so a failed grant cannot put the card in a screenshot.
  if xcrun simctl privacy "$UDID" grant location com.ghostlane.mini; then
    echo "Granted When In Use location to com.ghostlane.mini"
  else
    echo "WARNING: simctl privacy grant failed; the demo launch hides the location card anyway."
  fi
fi

# 2. Run only the UI tests. TEST_RUNNER_ variables reach the UI-test runner without the prefix (SCREENSHOT_DIR).
set +e
TEST_RUNNER_SCREENSHOT_DIR="$ABS_SHOTS" xcodebuild "${COMMON[@]}" \
  -resultBundlePath "$RESULT" \
  -only-testing:GhostLaneUITests \
  -skip-testing:GhostLaneUITests/GhostLaneAppStoreScreenshotTests \
  test-without-building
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

# The screenshots the CEO reviews (all of them are in the screenshots.zip artifact). A missing one is reported here
# (the failing test explains why); it does not change the exit status.
EXPECTED=(
  01-drive-idle 01b-drive-header 02-drive-free-drive 02b-drive-corner-buttons 02c-drive-gear 02d-drive-live-header 03-mode-hold-overlay-live 03-mode-switched-to-walk
  04-mode-hold-overlay 05-history 06-drive-detail-segments 07-routes 08-plan 09-markers 10-history-end
  11-bar-tracks-history 12-settings 12-settings-store 13-tutorial-1 13-tutorial-2 13-tutorial-3 13-tutorial-4
  14-tutorial-replay 15-settings-from-history 15-settings-from-plan 15-settings-from-drive
  15-settings-from-markers 15-settings-from-routes 16-speak-laps-off
)
for name in "${EXPECTED[@]}"; do
  if [ -z "$(find "$SHOTS" -name "$name*.png" -print -quit)" ]; then
    echo "WARNING: expected screenshot $name.png is missing"
  fi
done
cd build && zip -qr screenshots.zip screenshots && cd ..

exit $STATUS
