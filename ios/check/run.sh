#!/bin/bash
set -uo pipefail
ROOT=/tmp/padlink-check
cd "$(dirname "$0")/.."
if [ $# -gt 1 ]; then
  rm -rf "$ROOT"; BAD=0; BROKEN=0; LAST=""
  for w in "$@"; do
    if [ "$w" = compile ]; then LAST=compile; continue; fi # 프로젝트를 배포용으로 다시 만들어 시험이 빠지니 맨 뒤에
    if [ $BROKEN = 1 ]; then
      mkdir -p "$ROOT/check-$w"; printf 'FAIL\t%s\t%s\n' "$w" "앞 갈래에서 컴파일이 안 돼 건너뜀" > "$ROOT/check-$w/results.tsv"; continue
    fi
    echo "===== $w"; bash check/run.sh "$w"; RC=$?
    [ $RC = 0 ] || BAD=1
    [ $RC = 2 ] && BROKEN=1
  done
  if [ -n "$LAST" ]; then echo "===== compile"; bash check/run.sh compile || BAD=1; fi
  exit $BAD
fi
WHAT="$1"
OUT="$ROOT/check-$WHAT"
rm -rf "$OUT"; mkdir -p "$OUT/shots" "$OUT/cmd"
note() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$OUT/results.tsv"; }
fail() { note FAIL "$1" "$2"; grep -E "error:" "$3" | sort -u | head -40; exit 2; }

xcodebuild -version > "$OUT/xcode.txt"

if [ "$WHAT" = compile ]; then
  xcodegen generate # 배포 빌드와 똑같은 프로젝트(project.yml)로 다시 만든다
  xcodebuild -project PadLinkPad.xcodeproj -scheme PadLinkPad -configuration Release -sdk iphoneos \
    -destination 'generic/platform=iOS' -derivedDataPath ../build -quiet \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build > "$OUT/build.log" 2>&1 \
    || fail 컴파일 "기기용 컴파일 실패" "$OUT/build.log"
  note PASS 컴파일 "기기용(배포와 같은 설정) 오류 0"
  exit 0
fi

case "$WHAT" in
  phone) TYPE="iPhone 13 Pro" ;;
  se) TYPE="iPhone SE (3rd generation)" ;;
  pad) TYPE="iPad Pro (12.9-inch) (5th generation)" ;;
esac

RT=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
r = [x for x in json.load(sys.stdin)["runtimes"] if x["isAvailable"] and x["platform"] == "iOS"]
print(max(r, key=lambda x: [int(n) for n in x["version"].split(".")])["identifier"])')
echo "$RT" >> "$OUT/xcode.txt"
ID=$(xcrun simctl create "check-$WHAT" "$TYPE" "$RT") || { note FAIL "$WHAT" "시뮬레이터를 못 만듦($TYPE)"; exit 1; }
echo "$ID" > "$OUT/udid"
( xcrun simctl boot "$ID"; xcrun simctl bootstatus "$ID" -b ) > "$OUT/boot.log" 2>&1 &
BOOT=$!

[ -n "${BUILT:-}" ] || xcodebuild -project PadLinkPad.xcodeproj -scheme PadLinkPadCheck -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath ../build -quiet ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO build-for-testing > "$OUT/build.log" 2>&1 \
  || fail "$WHAT" "시뮬레이터용 컴파일 실패" "$OUT/build.log"
wait $BOOT
echo "컴파일·켜기 ${SECONDS}초"

xcrun simctl ui "$ID" appearance dark
xcrun simctl status_bar "$ID" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3
xcrun simctl install "$ID" ../build/Build/Products/Debug-iphonesimulator/PadLinkPad.app
xcrun simctl privacy "$ID" grant all com.plove.padlink
python3 check/fake_laptop.py "$OUT" > "$OUT/fake.log" 2>&1 &
FAKE=$!
START=$(date "+%Y-%m-%d %H:%M:%S")
TEST_RUNNER_CHECK_DIR="$OUT" TEST_RUNNER_CHECK_DEVICE="$WHAT" xcodebuild -project PadLinkPad.xcodeproj -scheme PadLinkPadCheck \
  -destination "id=$ID" -derivedDataPath ../build test-without-building > "$OUT/test.log" 2>&1
RC=$?
grep -E "Test Case.*(passed|failed)|error:|crash" "$OUT/test.log" | cut -c1-240 | head -40
echo "시험까지 ${SECONDS}초"
WARN='process == "PadLinkPad" AND subsystem == "com.apple.runtime-issues"'
if xcrun simctl spawn "$ID" log show --style ndjson --start "$START" --predicate "$WARN" > /tmp/runtime.raw 2> "$OUT/runtime-err.log"; then
  grep '"eventMessage"' /tmp/runtime.raw | head -40 > "$OUT/runtime.ndjson"
else # 못 읽은 것이 「경고 없음」으로 보이지 않게 예전 방식으로라도 받는다
  note INFO "$WHAT" "실행 경고를 자세히 못 받음(runtime-err.log)"
  xcrun simctl spawn "$ID" log show --style compact --start "$START" --predicate "$WARN" 2>/dev/null | grep "runtime-issues" | cut -c1-2000 | head -40 > "$OUT/runtime.log"
fi
if [ -s "$OUT/runtime.ndjson" ]; then
  xcrun simctl spawn "$ID" log show --style compact --start "$START" --predicate 'process == "PadLinkPad"' 2>/dev/null \
    | grep -oE 'PadLinkPad\[[0-9]+:[0-9a-f]+\]' | sed -E 's/PadLinkPad.([0-9]+):([0-9a-f]+)./\1 \2/' | awk '!s[$1]++' > "$OUT/main-threads.txt"
  for f in PadLinkPad PadLinkPad.debug.dylib; do dwarfdump --uuid "../build/Build/Products/Debug-iphonesimulator/PadLinkPad.app/$f" 2>/dev/null; done > "$OUT/app-uuid.txt"
fi
kill $FAKE; wait $FAKE 2>/dev/null
xcrun simctl shutdown "$ID"; xcrun simctl delete "$ID"

find ~/Library/Logs/DiagnosticReports -name "PadLinkPad*.ips" -newer "$OUT/udid" -exec cp {} "$OUT/" \; 2>/dev/null
ls "$OUT"/*.ips > /dev/null 2>&1 && note FAIL "$WHAT" "앱이 죽은 기록이 있음(.ips)"
[ -s "$OUT/results.tsv" ] || note FAIL "$WHAT" "시험이 시작되지 않음(test.log)"
if [ "$RC" != 0 ]; then
  while IFS= read -r l; do note FAIL "$WHAT" "시험이 도중에 멈춤: $l"; done < <(grep -E "error: -\[" "$OUT/test.log" \
    | grep -v " : failed - " | sed -E 's/.*error: -\[[^ ]+ ([^]]+)\] : /\1 /' | cut -c1-200 | sort -u | head -10)
  grep -q "^FAIL" "$OUT/results.tsv" || note FAIL "$WHAT" "시험이 끝까지 돌지 못함(xcodebuild $RC, test.log)"
fi
rm -rf "$OUT/cmd"
! grep -q "^FAIL" "$OUT/results.tsv"
