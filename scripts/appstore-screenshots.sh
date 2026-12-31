#!/bin/bash
# Makes the App Store screenshots with invented contents, on a simulator of its own that is deleted afterwards.
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE="$(xcrun simctl create "BoxApp screenshots" "${TYPE:-iPhone 17 Pro Max}")"
trap 'xcrun simctl shutdown "$DEVICE" 2>/dev/null; xcrun simctl delete "$DEVICE"' EXIT
xcodegen generate --quiet
xcodebuild build-for-testing -quiet -project BoxApp.xcodeproj -scheme BoxApp \
  -destination "platform=iOS Simulator,id=$DEVICE" -derivedDataPath build ONLY_ACTIVE_ARCH=YES
# Boots it if needed. Without a limit this waits forever when booting fails.
perl -e 'alarm 180; exec @ARGV' xcrun simctl bootstatus "$DEVICE" -b >/dev/null || { echo "The simulator did not start"; exit 1; }
xcrun simctl status_bar "$DEVICE" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
xcrun simctl install "$DEVICE" build/Build/Products/Debug-iphonesimulator/BoxApp.app
xcrun simctl privacy "$DEVICE" grant camera app.boxapp.ios
DATA="$(xcrun simctl get_app_container "$DEVICE" app.boxapp.ios data)/Library/Application Support/BoxApp"
mkdir -p "$DATA"
xcrun swift scripts/appstore-contents.swift "$DATA"
rm -rf build/store.xcresult
TEST_RUNNER_STORE_SCREENSHOTS=1 xcodebuild test-without-building -project BoxApp.xcodeproj -scheme BoxApp -derivedDataPath build \
  -destination "platform=iOS Simulator,id=$DEVICE" -only-testing BoxAppUITests/FlowTests/testStoreScreenshots \
  -resultBundlePath build/store.xcresult >build/store.log 2>&1 || { grep -E "error:" build/store.log; exit 1; }
rm -rf build/store-shots; mkdir -p build/store-shots appstore/screenshots
xcrun xcresulttool export attachments --path build/store.xcresult --output-path build/store-shots >/dev/null
python3 - <<'P'
import json, re, shutil
for test in json.load(open('build/store-shots/manifest.json')):
    for a in test['attachments']:
        name = re.match(r'\d-[a-z]+', a['suggestedHumanReadableName'])
        if name: shutil.copy('build/store-shots/' + a['exportedFileName'], f'appstore/screenshots/{name[0]}.png')
P
sips -g pixelWidth -g pixelHeight -g hasAlpha appstore/screenshots/*.png
