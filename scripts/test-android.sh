#!/bin/bash
# Runs all Android tests against a disposable Homebox in Docker and a fake AI. Never touches the server in .env.
# Uses its own emulator (created if missing: AVD boxapp_test) and leaves other running emulators and phones alone.
# Optional: PRIVATEMODE_API_KEY=... also tests real attestation and recognition.
set -euo pipefail
cd "$(dirname "$0")/.."
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
AVD=boxapp_test CONSOLE=5584 SERIAL=emulator-5584 IMAGE="system-images;android-35;google_apis;arm64-v8a"
PORT=17755 AI_PORT=17756
OUT=android/build/test; mkdir -p $OUT/shots
adb() { "$SDK/platform-tools/adb" -s $SERIAL "$@"; }
gradle() { (cd android && ./gradlew --console=plain -PwithoutDevEnv "$@"); }

STARTED=
if ! adb get-state >/dev/null 2>&1; then
  if ! "$SDK/emulator/emulator" -list-avds | grep -qx $AVD; then
    echo no | "$SDK/cmdline-tools/latest/bin/avdmanager" create avd -n $AVD -k "$IMAGE" -d pixel_8 >/dev/null
  fi
  "$SDK/emulator/emulator" -avd $AVD -port $CONSOLE -no-window -no-audio -no-boot-anim -no-snapshot-save \
    -camera-back virtualscene >$OUT/emulator.log 2>&1 &
  STARTED=$!
fi
source scripts/test-servers.sh
trap 'cleanup; [ -z "$STARTED" ] || kill "$STARTED" 2>/dev/null || true' EXIT

STATUS=0
# JVM tests run together with the build; the emulator boots meanwhile.
TEST_HOMEBOX_URL="$URL" TEST_HOMEBOX_API="$KEY" TEST_AI_URL="$AI_URL" \
  gradle testDebugUnitTest assembleDebug assembleDebugAndroidTest --continue >$OUT/build.log 2>&1 || STATUS=1
python3 - <<'P'
import glob, xml.etree.ElementTree as X
suites = [X.parse(f).getroot() for f in glob.glob('android/app/build/test-results/testDebugUnitTest/*.xml')]
print("JVM tests: %d, failed %d, skipped %d" % tuple(sum(int(s.get(k)) for s in suites) for k in ('tests', 'failures', 'skipped')))
for s in suites:
    for case in s.iter('testcase'):
        for failure in case.iter('failure'): print("  FAILED", case.get('name'), failure.get('message'))
P
if grep -E "^e: " $OUT/build.log; then exit 1; fi

adb wait-for-device
for _ in $(seq 120); do [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && break; sleep 1; done
adb uninstall app.boxapp.android >/dev/null 2>&1 || true # nothing left over from earlier runs
adb install -r -t android/app/build/outputs/apk/debug/app-debug.apk >/dev/null
adb install -r -t android/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk >/dev/null
# 10.0.2.2 is this computer as seen from the emulator.
adb shell am instrument -w -e homeboxURL "http://10.0.2.2:$PORT" -e homeboxKey "$KEY" -e aiURL "http://10.0.2.2:$AI_PORT" \
  ${PRIVATEMODE_API_KEY:+-e privatemodeKey "$PRIVATEMODE_API_KEY"} \
  app.boxapp.android.test/androidx.test.runner.AndroidJUnitRunner >$OUT/device.log 2>&1 || STATUS=1
rm -f $OUT/shots/*.png
adb exec-out run-as app.boxapp.android tar -C cache/shots -cf - . 2>/dev/null | tar -xf - -C $OUT/shots || true
grep -E "^OK|^Tests run|^[0-9]+\) |Error:|Exception:|INSTRUMENTATION_.*(crash|FAILED)" $OUT/device.log | head -30
grep -q "^OK" $OUT/device.log || STATUS=1
exit $STATUS
