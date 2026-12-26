#!/usr/bin/env bash
# Uploads an .ipa to App Store Connect (it then shows up in TestFlight).
# Reads ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8 (the key's text).
set -euo pipefail
umask 077

ipa=$1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
key="$work/AuthKey_$ASC_KEY_ID.p8"
printf '%s\n' "$ASC_KEY_P8" >"$key"

xcrun altool --upload-app -f "$ipa" -t ios \
  --api-key "$ASC_KEY_ID" --api-issuer "$ASC_ISSUER_ID" --p8-file-path "$key"
