#!/bin/bash
# App Store stills: runs GhostLaneAppStoreScreenshotTests on a 6.9-inch iPhone simulator
# (iPhone 16 Pro Max, or 17 / 18 Pro Max if 16 is missing) and writes PNGs under
# build/screenshots/appstore-6.9/. Sibling of ios-ui-screenshots; does not replace the 6.1-inch
# visual gate. Used by the "ios-appstore-screenshots" workflow. Also runnable on any Mac:
#   ./ci/appstore_screenshots.sh
# No signing (simulator build, CODE_SIGNING_ALLOWED=NO) and nothing is uploaded anywhere.
set -euo pipefail

cd "$(dirname "$0")/.."

PROJECT="GhostLane.xcodeproj"
SCHEME="GhostLaneUITests"
DERIVED="build/DerivedData"
RESULT="build/AppStoreUITestResults.xcresult"
SHOTS="build/screenshots/appstore-6.9"

xcodebuild -version

if [ "${USE_XCODEGEN:-0}" = "1" ]; then
  command -v xcodegen >/dev/null 2>&1 || brew install xcodegen
  xcodegen generate --spec project.yml
fi
xcodebuild -list -project "$PROJECT"

UDID="$(python3 ci/pick_simulator.py --six-nine)"
echo "Simulator UDID: $UDID"
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b || true
xcrun simctl status_bar "$UDID" override   --time "9:41"   --dataNetwork wifi --wifiMode active --wifiBars 3   --cellularMode active --cellularBars 4   --batteryState charged --batteryLevel 100 || true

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

xcodebuild "${COMMON[@]}" build-for-testing

APP="$(find "$DERIVED/Build/Products" -maxdepth 2 -name 'GhostLane.app' -path '*iphonesimulator*' | head -n 1)"
echo "App under test: ${APP:-<not found>}"
if [ -n "$APP" ]; then
  xcrun simctl install "$UDID" "$APP"
  if xcrun simctl privacy "$UDID" grant location com.ghostlane.mini; then
    echo "Granted When In Use location to com.ghostlane.mini"
  else
    echo "WARNING: simctl privacy grant failed; the demo launch hides the location card anyway."
  fi
fi

# Status bar again after install, immediately before the tests, so 9:41 / full signal / full battery sticks.
xcrun simctl status_bar "$UDID" override   --time "9:41"   --dataNetwork wifi --wifiMode active --wifiBars 3   --cellularMode active --cellularBars 4   --batteryState charged --batteryLevel 100 || true

set +e
TEST_RUNNER_SCREENSHOT_DIR="$ABS_SHOTS" \
TEST_RUNNER_APPSTORE_SCREENSHOTS=1 \
  xcodebuild "${COMMON[@]}" \
  -resultBundlePath "$RESULT" \
  -only-testing:GhostLaneUITests/GhostLaneAppStoreScreenshotTests \
  test-without-building
STATUS=$?
set -e

if [ -d "$RESULT" ]; then
  mkdir -p "$SHOTS/from-xcresult"
  xcrun xcresulttool export attachments --path "$RESULT" --output-path "$SHOTS/from-xcresult" || \
    echo "xcresulttool export attachments not available on this Xcode; PNGs from the test runner only."
fi

echo "=== App Store 6.9-inch screenshots ==="
find "$SHOTS" -name '*.png' -print | sort || true

EXPECTED=(
  01-drive-ghost
  02-track-live
  03-walk-lap
  04-plan
  05-summary
  06-markers
  07-history
)
for name in "${EXPECTED[@]}"; do
  if [ -z "$(find "$SHOTS" -name "$name*.png" -print -quit)" ]; then
    echo "WARNING: expected screenshot $name.png is missing"
  fi
done
# Zip only this pass so the 6.1-inch screenshots.zip is left alone if both scripts run on one machine.
rm -f build/screenshots-appstore-6.9.zip
# The directory is build/screenshots/appstore-6.9; zip it so the archive has the appstore-6.9/ prefix.
(cd build/screenshots && zip -qr ../screenshots-appstore-6.9.zip appstore-6.9)

exit $STATUS
