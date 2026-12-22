#!/bin/bash
set -e
app=$1
out=$2
mkdir -p "$out"
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; d=json.load(sys.stdin)["devices"]; a=[x for k in sorted(d) if "iOS" in k for x in d[k] if x["name"].startswith("iPhone 1")]; b=[x for x in a if x["name"] in ("iPhone 17","iPhone 16")]; print((b or a)[-1]["udid"])')
echo "$device" > /tmp/device
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b > /dev/null
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3
xcrun simctl install "$device" "$app"
id=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$app/Info.plist")

shot() {
  xcrun simctl ui "$device" appearance "$2"
  xcrun simctl terminate "$device" "$id" 2>/dev/null || true
  if [ -n "$3" ]; then
    SIMCTL_CHILD_NYROK_DEMO=$3 SIMCTL_CHILD_NYROK_SCREEN=$4 SIMCTL_CHILD_NYROK_TARGET=$5 xcrun simctl launch "$device" "$id" > /dev/null
  else
    xcrun simctl launch "$device" "$id" > /dev/null
  fi
  sleep 6
  xcrun simctl io "$device" screenshot "$out/$1.png" > /dev/null 2>&1
}

shot 1-empty dark "" "" ""
shot 2-home-dark dark on "" DE
shot 3-home-light light off "" DE
shot 4-usa dark on "" US
shot 5-servers-dark dark on servers DE
shot 6-servers-light light on servers DE
shot 7-settings-dark dark on settings DE
shot 8-settings-light light on settings DE
ls "$out"
