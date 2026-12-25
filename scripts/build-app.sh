#!/bin/bash
# Builds build/TinyClip.app. With --install, also puts it in ~/Applications,
# which is what adds "Compress with TinyClip" to the Finder right-click menu.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
app=build/TinyClip.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources" "$app/Contents/PlugIns"
cp App/Info.plist "$app/Contents/Info.plist"
cp .build/release/TinyClipApp "$app/Contents/MacOS/TinyClip"
# The command-line helper. The Raycast extension calls it for forecasts.
cp .build/release/tinyclip "$app/Contents/Helpers/tinyclip"
if [ ! -f App/AppIcon.icns ]; then
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o App/AppIcon.icns
fi
cp App/AppIcon.icns "$app/Contents/Resources/"
cp -R App/Logos "$app/Contents/Resources/"

# Finder Quick Actions (com.apple.services). Both share the same small binary and read TinyClipActionHost from Info.plist.
action_bin="build/TinyClipAction"
xcrun swiftc -O -parse-as-library -application-extension \
  -module-name TinyClipAction \
  -target "$(uname -m)-apple-macos14.0" \
  -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  -Xlinker -e -Xlinker _NSExtensionMain \
  -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
  Sources/TinyClipAction/ActionRequestHandler.swift \
  -o "$action_bin"
for pair in "CompressAction:CompressAction-Info.plist" "QuickCompressAction:QuickCompressAction-Info.plist"; do
  name="${pair%%:*}"
  plist="${pair#*:}"
  ext="$app/Contents/PlugIns/$name.appex"
  mkdir -p "$ext/Contents/MacOS"
  cp "$action_bin" "$ext/Contents/MacOS/TinyClipAction"
  cp "App/QuickActions/$plist" "$ext/Contents/Info.plist"
  codesign --force --sign - --entitlements App/QuickActions/Action.entitlements "$ext"
done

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

codesign --force --sign - "$app/Contents/Helpers/tinyclip"
codesign --force --sign - "$app"
echo "Built $app"
if [ "${1:-}" = "--install" ]; then
  if pgrep -xq TinyClip; then echo "Quit TinyClip first, then run this again." >&2; exit 1; fi
  mkdir -p ~/Applications
  rm -rf ~/Applications/TinyClip.app
  ditto "$app" ~/Applications/TinyClip.app
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f ~/Applications/TinyClip.app
  /System/Library/CoreServices/pbs -update
  for ext in ~/Applications/TinyClip.app/Contents/PlugIns/*.appex; do
    pluginkit -a "$ext" || true
  done
  pluginkit -e use -i com.yosofbadr.tinyclip.compress-action || true
  pluginkit -e use -i com.yosofbadr.tinyclip.quick-compress-action || true
  echo "Installed in ~/Applications"
fi
