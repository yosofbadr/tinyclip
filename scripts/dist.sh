#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(plutil -extract CFBundleShortVersionString raw App/Info.plist)"
build_version="$(plutil -extract CFBundleVersion raw App/Info.plist)"
app=build/TinyClip.app
zip_path="dist/TinyClip-${version}.zip"
dmg_path="dist/TinyClip-${version}.dmg"

scripts/build-app.sh
codesign --verify --deep --strict "$app"

rm -rf dist && mkdir dist
ditto -c -k --norsrc --keepParent "$app" "$zip_path"

sign_identity="${APPLE_SIGN_IDENTITY:--}"
has_notary=0
if [ "$sign_identity" != "-" ] \
  && [ -n "${APPLE_NOTARY_KEY_PATH:-}" ] \
  && [ -n "${APPLE_NOTARY_KEY_ID:-}" ] \
  && [ -n "${APPLE_NOTARY_ISSUER_ID:-}" ]; then
  has_notary=1
fi

notarize_artifact() {
  local artifact="$1"
  local notary_out notary_status notary_id
  notary_out="$(xcrun notarytool submit "$artifact" \
    --key "$APPLE_NOTARY_KEY_PATH" \
    --key-id "$APPLE_NOTARY_KEY_ID" \
    --issuer "$APPLE_NOTARY_ISSUER_ID" \
    --output-format plist \
    --wait)"
  notary_status="$(printf '%s' "$notary_out" | plutil -extract status raw - 2>/dev/null || true)"
  notary_id="$(printf '%s' "$notary_out" | plutil -extract id raw - 2>/dev/null || true)"
  echo "Notarization ($(basename "$artifact")) ${notary_id:-unknown}: ${notary_status:-unknown}"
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
}

if [ "$has_notary" -eq 1 ]; then
  notarize_artifact "$zip_path"
  xcrun stapler staple "$app"
  xcrun stapler validate "$app"

  # Re-zip after stapling so the distributed archive includes the stapled ticket.
  rm -f "$zip_path"
  ditto -c -k --norsrc --keepParent "$app" "$zip_path"
fi

dmg_stage="$(mktemp -d)"
trap 'rm -rf "$dmg_stage"' EXIT
ditto "$app" "$dmg_stage/TinyClip.app"
ln -s /Applications "$dmg_stage/Applications"
hdiutil create -volname "TinyClip" -srcfolder "$dmg_stage" -ov -format UDZO "$dmg_path"

if [ "$sign_identity" != "-" ]; then
  codesign --force --timestamp --sign "$sign_identity" "$dmg_path"
  codesign --verify --verbose=2 "$dmg_path"
fi

if [ "$has_notary" -eq 1 ]; then
  notarize_artifact "$dmg_path"
  xcrun stapler staple "$dmg_path"
  xcrun stapler validate "$dmg_path"
fi

sign_update_bin="${SPARKLE_SIGN_UPDATE:-}"
if [ -z "$sign_update_bin" ]; then
  sign_update_bin="$(command -v sign_update || true)"
fi

if [ -n "${SPARKLE_PRIVATE_KEY:-}" ] && [ -n "$sign_update_bin" ] && [ -x "$sign_update_bin" ]; then
  ed_signature="$(printf '%s' "$SPARKLE_PRIVATE_KEY" | "$sign_update_bin" -p --ed-key-file - "$zip_path" | tr -d '[:space:]')"
  if [ -z "$ed_signature" ]; then
    echo "Failed to sign $zip_path with Sparkle sign_update." >&2
    exit 1
  fi
  zip_length="$(stat -f%z "$zip_path")"
  pub_date="$(LC_ALL=C date -u +"%a, %d %b %Y %H:%M:%S +0000")"
  cat > dist/appcast.xml <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>TinyClip</title>
    <link>https://github.com/yosofbadr/tinyclip</link>
    <description>Most recent changes with links to updates.</description>
    <language>en</language>
    <item>
      <title>Version ${version}</title>
      <pubDate>${pub_date}</pubDate>
      <sparkle:version>${build_version}</sparkle:version>
      <sparkle:shortVersionString>${version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/yosofbadr/tinyclip/releases/download/v${version}/TinyClip-${version}.zip" sparkle:edSignature="${ed_signature}" length="${zip_length}" type="application/octet-stream" />
    </item>
  </channel>
</rss>
EOF
fi

checksum_files=("TinyClip-${version}.zip" "TinyClip-${version}.dmg")
if [ -f dist/appcast.xml ]; then
  checksum_files+=("appcast.xml")
fi
(cd dist && shasum -a 256 "${checksum_files[@]}" > SHA256SUMS)
