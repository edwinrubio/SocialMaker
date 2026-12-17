#!/bin/bash
# Renders the marketing screenshot templates to the App Store iPhone PNGs:
# 6.3" (1206x2622) and 6.9" (1320x2868). Templates are laid out at 1206x2622;
# the 6.9" set is the same layout zoomed to fill the larger canvas.
set -euo pipefail

SRC="$(cd "$(dirname "$0")/../docs/store/screenshots/marketing_src" && pwd)"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

render() { # out_dir width height zoom
  local out="$SRC/../$1" w="$2" h="$3" zoom="$4"
  mkdir -p "$out"
  for html in "$SRC"/*.html; do
    local name page
    name="$(basename "$html" .html)"
    if [ "$zoom" = "1" ]; then
      page="$html"
    else
      page="$(mktemp -t shot).html"
      sed "s|</head>|<style>body { zoom: $zoom; }</style></head>|" "$html" > "$page"
      # Relative asset paths must keep resolving against the source folder.
      sed -i '' "s|href=\"style.css\"|href=\"$SRC/style.css\"|;s|src=\"img/|src=\"$SRC/img/|g" "$page"
    fi
    "$CHROME" --headless --disable-gpu --screenshot="$out/$name.png" \
      --window-size="$w,$h" --force-device-scale-factor=1 \
      --hide-scrollbars "file://$page" 2>/dev/null
    sips -g pixelWidth -g pixelHeight "$out/$name.png" | tail -2
  done
}

render ios_6_3 1206 2622 1
render ios_6_9 1320 2868 1.094527
