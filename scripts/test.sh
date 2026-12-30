#!/bin/bash
# Runs all iOS tests against a disposable Homebox in Docker and a fake AI. Never touches the server in .env.
set -euo pipefail
cd "$(dirname "$0")/.."
UNIT_DEVICE="${UNIT_DEVICE:-iPhone 17e}"
UI_DEVICE="${UI_DEVICE:-iPhone 17}"
PORT=17745 AI_PORT=17746
source scripts/test-servers.sh

./scripts/fetch-privatemode.sh
xcodegen generate --quiet
xcodebuild build-for-testing -quiet -project BoxApp.xcodeproj -scheme BoxApp \
  -destination "generic/platform=iOS Simulator" -derivedDataPath build ONLY_ACTIVE_ARCH=YES ARCHS=arm64

# The suites are independent, so they run at the same time on two simulators.
export TEST_RUNNER_TEST_HOMEBOX_URL="$URL" TEST_RUNNER_TEST_HOMEBOX_API="$KEY" TEST_RUNNER_TEST_AI_URL="$AI_URL"
export TEST_RUNNER_TEST_PRIVATEMODE_KEY="${PRIVATEMODE_API_KEY:-}" # optional: also tests real attestation
suite() {
  rm -rf "build/$1.xcresult"
  xcodebuild test-without-building -project BoxApp.xcodeproj -scheme BoxApp -derivedDataPath build \
    -destination "platform=iOS Simulator,name=$2" -only-testing "$1" -resultBundlePath "build/$1.xcresult" >"build/$1.log" 2>&1
}
suite BoxAppTests "$UNIT_DEVICE" & UNIT=$!
suite BoxAppUITests "$UI_DEVICE" & UI=$!
STATUS=0
wait $UNIT || STATUS=1
wait $UI || STATUS=1
grep -hE "error:|✘|Test run with|Test Case .*(passed|failed|skipped)" build/BoxAppTests.log build/BoxAppUITests.log || true
exit $STATUS
