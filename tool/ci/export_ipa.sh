#!/usr/bin/env bash
# Signs an unsigned .xcarchive for the App Store, in a throwaway keychain.
# Reads DIST_CERT_P12_BASE64, DIST_CERT_PASSWORD and PROFILE_BASE64.
#
# Usage: export_ipa.sh Runner.xcarchive output-dir
set -euo pipefail
umask 077

archive=$1
output=$2
bundle_id=com.edwinrubio.socialMaker
team_id=5MJD5LZ348
work=$(mktemp -d)
keychain="$work/ci.keychain-db"
profile_path=
previous=()
while IFS= read -r line; do previous+=("$line"); done \
  < <(security list-keychains -d user | sed -E 's/^ *"(.*)"$/\1/')

cleanup() {
  security list-keychains -d user -s "${previous[@]}" || true
  security delete-keychain "$keychain" 2>/dev/null || true
  [ -z "$profile_path" ] || rm -f "$profile_path"
  rm -rf "$work"
}
trap cleanup EXIT

printf '%s' "$DIST_CERT_P12_BASE64" | base64 -d >"$work/cert.p12"
printf '%s' "$PROFILE_BASE64" | base64 -d >"$work/app.mobileprovision"

keychain_password=$(openssl rand -hex 24)
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$work/cert.p12" -k "$keychain" -P "$DIST_CERT_PASSWORD" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" "${previous[@]}"

security cms -D -i "$work/app.mobileprovision" >"$work/profile.plist"
uuid=$(/usr/libexec/PlistBuddy -c 'Print :UUID' "$work/profile.plist")
app_id=$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:application-identifier' "$work/profile.plist")
if [ "$app_id" != "$team_id.$bundle_id" ]; then
  echo "The provisioning profile is for $app_id" >&2
  exit 1
fi
profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$profiles"
if [ ! -e "$profiles/$uuid.mobileprovision" ]; then
  profile_path="$profiles/$uuid.mobileprovision"
  cp "$work/app.mobileprovision" "$profile_path"
fi

options="$work/ExportOptions.plist"
cp ios/store/ExportOptions.plist "$options"
/usr/libexec/PlistBuddy \
  -c 'Set :signingStyle manual' \
  -c 'Add :signingCertificate string Apple Distribution' \
  -c 'Add :provisioningProfiles dict' \
  -c "Add :provisioningProfiles:$bundle_id string $uuid" "$options"

xcodebuild -exportArchive -archivePath "$archive" -exportPath "$output" -exportOptionsPlist "$options"
