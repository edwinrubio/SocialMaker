#!/bin/bash
# Renders the marketing screenshot templates to the App Store 6.3" PNGs.
set -euo pipefail

SRC="$(cd "$(dirname "$0")/../docs/store/screenshots/marketing_src" && pwd)"
OUT="$SRC/../ios_6_3"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

mkdir -p "$OUT"
for html in "$SRC"/*.html; do
  name="$(basename "$html" .html)"
  "$CHROME" --headless --disable-gpu --screenshot="$OUT/$name.png" \
    --window-size=1206,2622 --force-device-scale-factor=1 \
    --hide-scrollbars "file://$html" 2>/dev/null
  sips -g pixelWidth -g pixelHeight "$OUT/$name.png" | tail -2
done
