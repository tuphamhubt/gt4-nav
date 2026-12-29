#!/bin/bash
# Build cho máy ảo, mở từng màn hình và chụp lại. GPS giả ở Bưu điện TP.HCM.
set -uo pipefail
mkdir -p shots
xcodebuild -project GT4Nav.xcodeproj -scheme GT4Nav -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO build > shots/build.log 2>&1
if [ $? -ne 0 ]; then grep -E "error:" shots/build.log | sort -u | head -60 | tee shots/errors.txt; rm shots/build.log; exit 1; fi
rm shots/build.log
app="build/Build/Products/Debug-iphonesimulator/GT4Nav.app"
id=com.tuphamhubt.gt4nav
xcrun simctl list devices available | grep iPhone | tail -20 | tee shots/devices.txt
udid=$(xcrun simctl list devices available | grep -E "iPhone .*(Pro Max|Plus)" | tail -1 | grep -oE "[0-9A-F-]{36}")
xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" -b
xcrun simctl status_bar "$udid" override --time 09:41 --batteryState charged --batteryLevel 100 || true
xcrun simctl install "$udid" "$app"
xcrun simctl privacy "$udid" grant location "$id"
xcrun simctl location "$udid" set 10.77993,106.69990

shot() { # tên, chế độ, các mốc giây
  local name="$1" mode="$2"; shift 2
  xcrun simctl terminate "$udid" "$id" 2>/dev/null
  SIMCTL_CHILD_GT4NAV_DEMO="$mode" xcrun simctl launch --stdout="$PWD/shots/$name.out" --stderr="$PWD/shots/$name.err" "$udid" "$id"
  local last=0
  for s in "$@"; do
    sleep $((s - last)); last=$s
    xcrun simctl io "$udid" screenshot "shots/$name-$s.png" >/dev/null 2>&1
  done
}
shot home none 12
shot preview preview 14
shot nav nav 16 24 32 40 60
xcrun simctl ui "$udid" appearance dark
shot dark nav 18 30
xcrun simctl ui "$udid" appearance light
shot settings settings 6
shot search search 8
shot watch watch 6
shot arrive arrive 110
shot watchlink watchlink 8
# Máy chủ VIETMAP trả lời thế nào khi key sai (để app báo đúng lỗi)
for path in "autocomplete/v4?text=ho%20guom" "route/v4?point=10.779,106.699&point=10.777,106.695&vehicle=motorcycle"; do
  curl -s -m 15 -w '\nHTTP %{http_code}\n' "https://maps.vietmap.vn/api/$path&apikey=khong-hop-le" | head -c 600
done > shots/vietmap.txt
# Còn chạy hay đã văng
xcrun simctl spawn "$udid" launchctl list | grep gt4nav | tee shots/alive.txt
cp ~/Library/Logs/DiagnosticReports/GT4Nav* shots/ 2>/dev/null
for f in shots/*.png; do sips -Z 1100 "$f" >/dev/null; done
true
