#!/bin/zsh
# App Store screenshots from the simulators: 6.9" iPhone (1320x2868) and 13" iPad (2064x2752), with a clean status
# bar. Runs on a Mac with Xcode (kenjaku); needs a Debug simulator build, which has the -open/-clip hooks.
#   zsh tools/store-shots.sh <out dir>
set -e
OUT=${1:?out dir}
ROOT=${0:A:h:h}
APP=$ROOT/build/dd/Build/Products/Debug-iphonesimulator/Orbit.app
RUNTIME=com.apple.CoreSimulator.SimRuntime.iOS-27-2
# For localized captures pass a folder per locale, e.g. SHOT_LOCALE=tr and an output path ending in /tr.
case ${SHOT_LOCALE:-en-US} in
  en-US) languages='(en)'; region=en_US ;;
  tr) languages='(tr)'; region=tr_TR ;;
  *) echo "SHOT_LOCALE must be en-US or tr" >&2; exit 2 ;;
esac
mkdir -p "$OUT"

shoot() {  # device name, device type, file prefix
  local name=$1 type=$2 prefix=$3
  xcrun simctl list devices available | grep -q "    $name (" || xcrun simctl create "$name" "$type" $RUNTIME >/dev/null
  xcrun simctl bootstatus "$name" -b >/dev/null
  xcrun simctl status_bar "$name" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
  xcrun simctl uninstall "$name" dev.cobanov.orbit 2>/dev/null || true
  xcrun simctl install "$name" "$APP"
  # The first launches on a fresh simulator compile shaders and draw late: one run to warm it up.
  xcrun simctl launch "$name" dev.cobanov.orbit -open sample >/dev/null
  sleep 10
  xcrun simctl terminate "$name" dev.cobanov.orbit
  local n=0
  for args wait in \
      "-open sample -clip 0" 4.4 \
      "-open sample -clip 1 -darkTheme YES" 4.0 \
      "-open sample -clip 1 -wireframe" 4.0 \
      "-open sample -info" 4.0 \
      "" 3; do
    n=$((n + 1))
    xcrun simctl launch "$name" dev.cobanov.orbit ${=args} -AppleLanguages "$languages" -AppleLocale "$region" >/dev/null
    sleep $wait
    xcrun simctl io "$name" screenshot "$OUT/$prefix-$n.png" >/dev/null 2>&1
    xcrun simctl terminate "$name" dev.cobanov.orbit
  done
  xcrun simctl status_bar "$name" clear
}

shoot "iPhone 17 Pro Max" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max iphone
shoot "iPad Pro 13-inch (M5)" "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB" ipad
sips -g pixelWidth -g pixelHeight "$OUT"/*.png | paste - - - | awk '{print $1, $3 "x" $5}'
