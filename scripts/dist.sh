#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(plutil -extract CFBundleShortVersionString raw App/Info.plist)"
app=build/TinyClip.app
zip_path="dist/TinyClip-${version}.zip"

scripts/build-app.sh
codesign --verify --deep --strict "$app"

rm -rf dist && mkdir dist
ditto -c -k --norsrc --keepParent "$app" "$zip_path"

sign_identity="${APPLE_SIGN_IDENTITY:--}"
if [ "$sign_identity" != "-" ] \
  && [ -n "${APPLE_NOTARY_KEY_PATH:-}" ] \
  && [ -n "${APPLE_NOTARY_KEY_ID:-}" ] \
  && [ -n "${APPLE_NOTARY_ISSUER_ID:-}" ]; then
  notary_out="$(xcrun notarytool submit "$zip_path" \
    --key "$APPLE_NOTARY_KEY_PATH" \
    --key-id "$APPLE_NOTARY_KEY_ID" \
    --issuer "$APPLE_NOTARY_ISSUER_ID" \
    --output-format plist \
    --wait)"
  notary_status="$(printf '%s' "$notary_out" | plutil -extract status raw - 2>/dev/null || true)"
  notary_id="$(printf '%s' "$notary_out" | plutil -extract id raw - 2>/dev/null || true)"
  echo "Notarization ${notary_id:-unknown}: ${notary_status:-unknown}"
  if [ "$notary_status" != "Accepted" ]; then
    printf '%s\n' "$notary_out" >&2
    if [ -n "$notary_id" ]; then
      xcrun notarytool log "$notary_id" \
        --key "$APPLE_NOTARY_KEY_PATH" \
        --key-id "$APPLE_NOTARY_KEY_ID" \
        --issuer "$APPLE_NOTARY_ISSUER_ID" >&2 || true
    fi
    exit 1
  fi

  xcrun stapler staple "$app"
  xcrun stapler validate "$app"

  # Re-zip after stapling so the distributed archive includes the stapled ticket.
  rm -f "$zip_path"
  ditto -c -k --norsrc --keepParent "$app" "$zip_path"
fi

(cd dist && shasum -a 256 "TinyClip-${version}.zip" > SHA256SUMS)
