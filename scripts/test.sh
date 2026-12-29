#!/bin/bash
# Runs all tests against a disposable Homebox in Docker and a fake AI. Never touches the server in .env.
set -euo pipefail
cd "$(dirname "$0")/.."
UNIT_DEVICE="${UNIT_DEVICE:-iPhone 17e}"
UI_DEVICE="${UI_DEVICE:-iPhone 17}"
PORT=17745 AI_PORT=17746 NAME="boxapp-test-$$"
URL="http://127.0.0.1:$PORT"

cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; [ -z "${AI_PID:-}" ] || kill "$AI_PID" 2>/dev/null || true; }
trap cleanup EXIT

docker run -d --name "$NAME" -p "127.0.0.1:$PORT:7745" -e HBOX_OPTIONS_ALLOW_REGISTRATION=true \
  -e HBOX_AUTH_API_KEY_PEPPER="$(openssl rand -hex 32)" ghcr.io/sysadminsmedia/homebox:0.27.1 >/dev/null
python3 scripts/fake_ai.py $AI_PORT & AI_PID=$!
for _ in $(seq 60); do curl -fs "$URL/api/v1/status" >/dev/null && break; sleep 0.5; done

post() { curl -fsS -H 'Content-Type: application/json' "${@:3}" -d "$2" "$URL/api/v1/$1"; }
json() { python3 -c "import json,sys; print(json.load(sys.stdin)['token'])"; }
post users/register '{"name":"t","email":"t@example.com","password":"testtest1234","token":""}'
LOGIN=$(post users/login '{"username":"t@example.com","password":"testtest1234"}' | json)
KEY=$(post users/self/api-keys '{"name":"test"}' -H "Authorization: Bearer ${LOGIN#Bearer }" | json)

./scripts/fetch-privatemode.sh
xcodegen generate --quiet
xcodebuild build-for-testing -quiet -project BoxApp.xcodeproj -scheme BoxApp \
  -destination "generic/platform=iOS Simulator" -derivedDataPath build ONLY_ACTIVE_ARCH=YES ARCHS=arm64

# The suites are independent, so they run at the same time on two simulators.
export TEST_RUNNER_TEST_HOMEBOX_URL="$URL" TEST_RUNNER_TEST_HOMEBOX_API="$KEY" TEST_RUNNER_TEST_AI_URL="http://127.0.0.1:$AI_PORT"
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
