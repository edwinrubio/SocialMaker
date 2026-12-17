#!/bin/bash
# Renders the marketing screenshot templates to the store PNGs:
# App Store 6.3" (1206x2622) and 6.9" (1320x2868), and Google Play phone
# (1080x1920, exact 9:16) plus the 1024x500 feature graphic. Templates are
# laid out at 1206x2622; the other sizes are the same layout zoomed.
set -euo pipefail

SRC="$(cd "$(dirname "$0")/../docs/store/screenshots/marketing_src" && pwd)"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

shot() { # out_png width height url
  "$CHROME" --headless --disable-gpu --screenshot="$1" \
    --window-size="$2,$3" --force-device-scale-factor=1 \
    --hide-scrollbars "$4" 2>/dev/null
  sips -g pixelWidth -g pixelHeight "$1" | tail -2
}

render() { # out_dir width height zoom extra_css
  local out="$SRC/../$1" w="$2" h="$3" zoom="$4" extra="${5-}"
  mkdir -p "$out"
  for html in "$SRC"/*.html; do
    local name page
    name="$(basename "$html" .html)"
    if [ "$zoom" = "1" ] && [ -z "$extra" ]; then
      page="$html"
    else
      page="$(mktemp -t shot).html"
      sed "s|</head>|<style>body { zoom: $zoom; } $extra</style></head>|" "$html" > "$page"
      # Relative asset paths must keep resolving against the source folder.
      sed -i '' "s|href=\"style.css\"|href=\"$SRC/style.css\"|;s|src=\"img/|src=\"$SRC/img/|g" "$page"
    fi
    shot "$out/$name.png" "$w" "$h" "file://$page"
  done
}

render ios_6_3 1206 2622 1
render ios_6_9 1320 2868 1.094527
# Google Play wants exact 9:16; the layout is taller, so it is zoomed to fit
# the height and centered over a night-colored letterbox.
render android_phone 1080 1920 0.73226 \
  "html { width: 1080px; height: 1920px; background: #0c0912; } body { margin-left: 134px; }"

mkdir -p "$SRC/../android_phone"
shot "$SRC/../android_phone/feature_graphic.png" 1024 500 "file://$SRC/play_feature/feature.html"
