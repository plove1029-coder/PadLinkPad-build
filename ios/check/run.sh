#!/bin/bash
set -uo pipefail
OUT=/tmp/padlink-check
ONLY="${1:-}"
rm -rf "$OUT"; mkdir -p "$OUT/shots" "$OUT/cmd"
cd "$(dirname "$0")/.."
note() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$OUT/results.tsv"; }

xcodebuild -version > "$OUT/xcode.txt"
xcrun simctl list runtimes >> "$OUT/xcode.txt"

echo "::group::기기용 컴파일"
if xcodebuild -project PadLinkPad.xcodeproj -scheme PadLinkPad -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath ../build -quiet \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build > "$OUT/build-device.log" 2>&1
then note PASS 컴파일 "기기용(배포와 같은 설정) 오류 0"
else note FAIL 컴파일 "기기용 컴파일 실패"; grep -E "error:" "$OUT/build-device.log" | sort -u | head -40; exit 1; fi
echo "::endgroup::"

echo "::group::시뮬레이터용 컴파일"
if xcodebuild -project PadLinkPad.xcodeproj -scheme PadLinkPadCheck -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath ../build -quiet ARCHS=arm64 build-for-testing > "$OUT/build-sim.log" 2>&1
then note PASS 컴파일 "시뮬레이터용 오류 0"
else note FAIL 컴파일 "시뮬레이터용 컴파일 실패"; grep -E "error:" "$OUT/build-sim.log" | sort -u | head -40; exit 1; fi
echo "::endgroup::"

APP=../build/Build/Products/Debug-iphonesimulator/PadLinkPad.app
RT=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
r = [x for x in json.load(sys.stdin)["runtimes"] if x["isAvailable"] and x["platform"] == "iOS"]
print(max(r, key=lambda x: [int(n) for n in x["version"].split(".")])["identifier"])')
echo "$RT" >> "$OUT/xcode.txt"
python3 check/fake_laptop.py "$OUT" > "$OUT/fake.log" 2>&1 &
FAKE=$!

run() { # 짧은 이름, 기기 종류
  [ -n "$ONLY" ] && [ "$ONLY" != "$1" ] && return
  echo "::group::$1"
  local id start
  id=$(xcrun simctl create "check-$1" "$2" "$RT") || { note FAIL "$1" "시뮬레이터를 못 만듦($2)"; return; }
  xcrun simctl boot "$id"
  xcrun simctl bootstatus "$id" -b | tail -1
  xcrun simctl ui "$id" appearance dark
  xcrun simctl status_bar "$id" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3
  xcrun simctl install "$id" "$APP"
  xcrun simctl privacy "$id" grant all com.plove.padlink
  echo "$id" > "$OUT/udid"
  start=$(date "+%Y-%m-%d %H:%M:%S")
  TEST_RUNNER_CHECK_DIR="$OUT" TEST_RUNNER_CHECK_DEVICE="$1" xcodebuild -project PadLinkPad.xcodeproj -scheme PadLinkPadCheck \
    -destination "id=$id" -derivedDataPath ../build -resultBundlePath "$OUT/../$1.xcresult" test-without-building > "$OUT/test-$1.log" 2>&1
  grep -E "Test Case.*(passed|failed)|error:|crash" "$OUT/test-$1.log" | cut -c1-240 | head -40
  xcrun simctl spawn "$id" log show --style compact --start "$start" \
    --predicate 'process == "PadLinkPad" AND subsystem == "com.apple.runtime-issues"' 2>/dev/null | tail -n +2 | cut -c1-400 | sort -u -k5 | head -40 > "$OUT/runtime-$1.log"
  xcrun simctl shutdown "$id"; xcrun simctl delete "$id"
  echo "::endgroup::"
}

run phone "iPhone 13 Pro"
run se "iPhone SE (3rd generation)"
run pad "iPad Pro (12.9-inch) (5th generation)"
kill $FAKE

cp ~/Library/Logs/DiagnosticReports/PadLinkPad*.ips "$OUT/" 2>/dev/null && note FAIL 앱 "앱이 죽은 기록이 있음(.ips)"
rm -rf "$OUT/cmd"
if grep -q "^FAIL" "$OUT/results.tsv"; then exit 1; fi
