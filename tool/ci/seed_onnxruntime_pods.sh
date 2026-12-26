#!/usr/bin/env bash
# Seeds the CocoaPods cache with onnxruntime 1.28.0.
#
# download.onnxruntime.ai serves a certificate for another host name
# (microsoft/onnxruntime#34408), so `pod install` cannot download these pods.
# Rather than turn TLS checks off, take them from a release of this repository
# and accept only the exact archives pinned here. The podspecs come from the
# CocoaPods CDN and must match the checksums in Podfile.lock.
#
# Remove this script once the upstream host is fixed.
#
# Usage: seed_onnxruntime_pods.sh [directory with the two zips]
set -euo pipefail

VERSION=1.28.0
MIRROR=https://github.com/edwinrubio/SocialMaker/releases/download/ci-deps-onnxruntime-$VERSION
CACHE=${CP_CACHE_DIR:-"$HOME/Library/Caches/CocoaPods"}/Pods
LOCAL=${1:-}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

seed() { # name  podspec-dir  podspec-sha1  zip-sha256
  local name=$1 dir=$2 spec_sha=$3 zip_sha=$4
  local key="$VERSION-${spec_sha:0:5}"
  local zip="$work/$name.zip" spec="$work/$name.podspec.json"

  if [ -n "$LOCAL" ]; then
    cp "$LOCAL/$name.zip" "$zip"
  else
    curl -fsSL --proto '=https' --retry 3 -o "$zip" "$MIRROR/$name.zip"
  fi
  echo "$zip_sha  $zip" | shasum -a 256 -c -

  curl -fsSL --proto '=https' --retry 3 -o "$spec" \
    "https://cdn.cocoapods.org/Specs/$dir/$name/$VERSION/$name.podspec.json"
  echo "$spec_sha  $spec" | shasum -a 1 -c -

  rm -rf "${CACHE:?}/Release/$name/$key"
  mkdir -p "$CACHE/Release/$name/$key" "$CACHE/Specs/Release/$name"
  unzip -q "$zip" -d "$CACHE/Release/$name/$key"
  cp "$spec" "$CACHE/Specs/Release/$name/$key.podspec.json"
}

# CocoaPods empties a cache that another version of it wrote (or that has no
# version at all), so do that first instead of losing the seeded pods.
pod_version=$(pod --version)
if [ "$(cat "$CACHE/VERSION" 2>/dev/null)" != "$pod_version" ]; then
  rm -rf "${CACHE:?}"
  mkdir -p "$CACHE"
  printf '%s' "$pod_version" >"$CACHE/VERSION"
fi

seed onnxruntime-c 3/a/a 1cf87aaca94f53ab33bb9729104ec0a5b88291e9 \
  1851a87a367e955fdc1ac5f58bc91bcd15f28c11db0417bf5f0efc0cafee2deb
seed onnxruntime-objc 8/2/b f98b9629e1f78020afc354e33a5afd947654c76d \
  c7c752ebfe7c792f43ad87c996fd7ed190a68b405713d314c4e13c9a44a68128
