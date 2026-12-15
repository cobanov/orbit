#!/bin/zsh
# Takes the five Mac App Store screenshots (2880x1800) of a Debug Mac Catalyst build, which has the -open/-clip/
# -windowSize hooks. Needs a Mac whose terminal may record the screen (the Mac mini; kenjaku's SSH can't).
#   zsh tools/mac-shots.sh path/to/Orbit.app out-dir
set -e
APP=${1:A}
OUT=${2:A}
# For localized captures pass a folder per locale, e.g. SHOT_LOCALE=tr and an output path ending in /tr.
case ${SHOT_LOCALE:-en-US} in
  en-US) languages='(en)'; region=en_US ;;
  tr) languages='(tr)'; region=tr_TR ;;
  *) echo "SHOT_LOCALE must be en-US or tr" >&2; exit 2 ;;
esac
mkdir -p "$OUT"
WID=$(mktemp -d)/wid
cat > $WID.swift <<'SWIFT'
import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
for w in list where (w["kCGWindowOwnerName"] as? String) == "orbit" && (w["kCGWindowLayer"] as? Int) == 0 {
    print(w["kCGWindowNumber"]!)
}
SWIFT
swiftc -O $WID.swift -o $WID 2>/dev/null
n=0
for args wait in \
    "-open sample -clip 0" 6 \
    "-open sample -clip 1 -darkTheme YES" 6 \
    "-open sample -clip 1 -wireframe" 6 \
    "-open sample -info" 6 \
    "-open sample -clips 1" 6.3; do
  n=$((n + 1))
  pkill -x Orbit 2>/dev/null || true
  sleep 1
  # In front (an inactive window draws grey), localized formats, and a fresh window at the App Store's 1440x900.
  open -n -a "$APP" --args -ApplePersistenceIgnoreState YES -AppleLanguages "$languages" -AppleLocale "$region" \
    -windowSize 1440x900 ${=args}
  sleep $wait
  screencapture -o -x -l $($WID | head -1) "$OUT/mac-$n.png"
  echo "$OUT/mac-$n.png $(sips -g pixelWidth -g pixelHeight "$OUT/mac-$n.png" | awk '/pixel/ {printf "%s ", $2}')"
done
pkill -x Orbit 2>/dev/null || true
