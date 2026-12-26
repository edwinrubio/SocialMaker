#!/usr/bin/env bash
# Installs the pinned Flutter SDK into $1 and puts it on the PATH of the next
# workflow steps. The tag must resolve to the pinned commit: a moved tag fails.
set -euo pipefail

VERSION=3.47.7
REVISION=abaf9c523780a608bd46686fd5e53740a07077f8
TARGET=${1:-"$RUNNER_TEMP/flutter"}

git clone --quiet --depth 1 --branch "$VERSION" https://github.com/flutter/flutter.git "$TARGET"
actual=$(git -C "$TARGET" rev-parse HEAD)
if [ "$actual" != "$REVISION" ]; then
  echo "Flutter $VERSION is $actual, expected $REVISION" >&2
  exit 1
fi
if [ -n "${GITHUB_PATH:-}" ]; then
  echo "$TARGET/bin" >>"$GITHUB_PATH"
fi
"$TARGET/bin/flutter" config --no-analytics >/dev/null
"$TARGET/bin/flutter" --version
