#!/bin/bash
# Builds build/TinyClip.app. With --install, also puts it in ~/Applications,
# which is what adds "Compress with TinyClip" to the Finder right-click menu.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
app=build/TinyClip.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Helpers" "$app/Contents/Resources"
cp App/Info.plist "$app/Contents/Info.plist"
cp .build/release/TinyClipApp "$app/Contents/MacOS/TinyClip"
# The command-line helper. The Raycast extension calls it for forecasts.
cp .build/release/tinyclip "$app/Contents/Helpers/tinyclip"

sparkle_src=""
for candidate in \
  .build/release/Sparkle.framework \
  .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework; do
  if [ -d "$candidate" ]; then
    sparkle_src="$candidate"
    break
  fi
done
if [ -z "$sparkle_src" ]; then
  echo "Sparkle.framework not found in .build/release or .build/artifacts." >&2
  exit 1
fi
ditto "$sparkle_src" "$app/Contents/Frameworks/Sparkle.framework"

if ! otool -l "$app/Contents/MacOS/TinyClip" | awk '/LC_RPATH/{f=1;next} f && /path /{print $2; f=0}' | grep -Fxq '@executable_path/../Frameworks'; then
  install_name_tool -add_rpath '@executable_path/../Frameworks' "$app/Contents/MacOS/TinyClip"
fi

if [ ! -f App/AppIcon.icns ]; then
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o App/AppIcon.icns
fi
cp App/AppIcon.icns "$app/Contents/Resources/"
cp -R App/Logos "$app/Contents/Resources/"

# Shortcuts reads what "Compress Video" does from a file that Xcode normally makes. SwiftPM doesn't,
# but it leaves everything the tool needs in the build folder.
objects=.build/out/Intermediates.noindex/tinyclip.build/Release/TinyClipApp-p.build/Objects-normal/$(uname -m)
if tool=$(xcrun --find appintentsmetadataprocessor 2>/dev/null) && [ -f "$objects/TinyClipApp.SwiftFileList" ]; then
  ls "$objects"/*.swiftconstvalues > build/constvalues.txt
  "$tool" --force --output "$app/Contents/Resources" --module-name TinyClipApp \
    --source-file-list "$objects/TinyClipApp.SwiftFileList" --swift-const-vals-list build/constvalues.txt \
    --toolchain-dir "${tool%/usr/bin/*}" --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
    --xcode-version "$(xcodebuild -version | awk '/Build version/ { print $3 }')" \
    --platform-family macOS --deployment-target 14.0 --target-triple "$(uname -m)-apple-macos14.0"
else
  echo "Built without the Shortcuts action. It needs Xcode 27 or later." >&2
fi

sign_identity="${APPLE_SIGN_IDENTITY:--}"
sparkle_fw="$app/Contents/Frameworks/Sparkle.framework"
sparkle_ver="$sparkle_fw/Versions/B"
if [ "$sign_identity" = "-" ]; then
  codesign --force --sign - "$app/Contents/Helpers/tinyclip"
  codesign --force --sign - "$app"
  codesign --verify --deep --strict "$app"
else
  # Sign Sparkle in strict inside-out order before signing the outer app bundle.
  codesign --force --options runtime --timestamp --sign "$sign_identity" "$sparkle_ver/XPCServices/Installer.xpc"
  codesign --force --options runtime --timestamp --sign "$sign_identity" "$sparkle_ver/XPCServices/Downloader.xpc"
  codesign --force --options runtime --timestamp --sign "$sign_identity" "$sparkle_ver/Updater.app"
  codesign --force --options runtime --timestamp --sign "$sign_identity" "$sparkle_ver/Autoupdate"
  codesign --force --options runtime --timestamp --sign "$sign_identity" "$sparkle_fw"

  for nested_dir in "$app/Contents/PlugIns" "$app/Contents/XPCServices" "$app/Contents/Library" "$app/Contents/Helpers"; do
    [ -d "$nested_dir" ] || continue
    while IFS= read -r -d '' item; do
      codesign --force --options runtime --timestamp --sign "$sign_identity" "$item"
    done < <(find "$nested_dir" -depth ! -type l \( -name '*.dylib' -o -name '*.framework' -o -name '*.appex' -o -name '*.xpc' -o -name '*.app' -o \( -type f -perm +111 \) \) -print0)
  done

  app_sign_args=(--force --options runtime --timestamp --sign "$sign_identity")
  if [ -f App/TinyClip.entitlements ]; then
    app_sign_args+=(--entitlements App/TinyClip.entitlements)
  elif [ -f App/entitlements.plist ]; then
    app_sign_args+=(--entitlements App/entitlements.plist)
  else
    app_sign_args+=(--preserve-metadata=entitlements)
  fi
  codesign "${app_sign_args[@]}" "$app"
  codesign --verify --deep --strict --verbose=2 "$app"
fi
echo "Built $app"
if [ "${1:-}" = "--install" ]; then
  if pgrep -xq TinyClip; then echo "Quit TinyClip first, then run this again." >&2; exit 1; fi
  mkdir -p ~/Applications
  rm -rf ~/Applications/TinyClip.app
  ditto "$app" ~/Applications/TinyClip.app
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f ~/Applications/TinyClip.app
  /System/Library/CoreServices/pbs -update
  echo "Installed in ~/Applications"
fi
