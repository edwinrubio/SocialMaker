#!/usr/bin/env bash
# Replaces the signature of an app bundle with the Play upload key's.
# Reads KEYSTORE_BASE64, KEYSTORE_PASSWORD, KEY_ALIAS and KEY_PASSWORD.
#
# Usage: sign_aab.sh app.aab
set -euo pipefail
umask 077

aab=$1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
printf '%s' "$KEYSTORE_BASE64" | base64 -d >"$work/upload.jks"

# The build job has no key, so Gradle signed with a throwaway debug one.
zip -qd "$aab" 'META-INF/*.SF' 'META-INF/*.RSA' 'META-INF/*.DSA' 'META-INF/*.EC' 'META-INF/MANIFEST.MF' || true

# Passwords go through the environment, never the command line.
jarsigner -keystore "$work/upload.jks" -storepass:env KEYSTORE_PASSWORD -keypass:env KEY_PASSWORD \
  -sigalg SHA256withRSA -digestalg SHA-256 "$aab" "$KEY_ALIAS" >/dev/null

keytool -list -v -keystore "$work/upload.jks" -storepass:env KEYSTORE_PASSWORD -alias "$KEY_ALIAS" |
  sed -n 's/.*SHA256: //p' | head -1 >"$work/expected"
keytool -printcert -jarfile "$aab" | sed -n 's/.*SHA256: //p' >"$work/actual"
if [ ! -s "$work/expected" ] || ! cmp -s "$work/expected" "$work/actual"; then
  echo "The bundle is not signed with the upload key" >&2
  exit 1
fi
jarsigner -verify "$aab" >/dev/null
echo "Signed with the upload key"
