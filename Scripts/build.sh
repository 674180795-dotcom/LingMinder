#!/bin/zsh
set -euo pipefail
TASK_ROOT=${0:A:h:h}
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk
TASK_BUILD="$TASK_ROOT/build"
mkdir -p "$TASK_BUILD" /private/tmp/lingminder-swift-cache
TASK_STAGE=$(mktemp -d "$TASK_BUILD/.package.XXXXXX")
trap 'rm -rf "$TASK_STAGE"' EXIT
APP="$TASK_STAGE/灵提醒.app"
TASK_RESOURCES="$APP/Contents/Resources"
mkdir -p "$APP/Contents/MacOS" "$TASK_RESOURCES"
if [[ ! -f "$TASK_ROOT/Resources/Audio/ticking.m4a" ]]; then
  xcrun swift -sdk "$SDK" -module-cache-path /private/tmp/lingminder-swift-cache "$TASK_ROOT/Scripts/extract-audio.swift" "$TASK_ROOT/Resources/Audio"
fi
xcrun swift -sdk "$SDK" -module-cache-path /private/tmp/lingminder-swift-cache "$TASK_ROOT/Scripts/icon.swift" \
  "$TASK_STAGE/LingMinder.iconset" "$TASK_ROOT/Resources/IconArtwork.png" "$TASK_RESOURCES/StatusIcon.png" "$TASK_ROOT/Resources/StatusArtwork.png"
iconutil -c icns "$TASK_STAGE/LingMinder.iconset" -o "$TASK_RESOURCES/LingMinder.icns"
/usr/bin/afconvert -f caff -d LEI16 "$TASK_ROOT/Resources/Audio/notification.mp3" "$TASK_RESOURCES/notification.caf"
ditto --norsrc --noextattr --noqtn "$TASK_ROOT/Resources/Audio" "$TASK_RESOURCES/Audio"

TASK_SWIFT_FLAGS=(-sdk "$SDK" -target arm64-apple-macos14.0 -swift-version 5 -module-cache-path /private/tmp/lingminder-swift-cache -Osize)
xcrun swiftc "${TASK_SWIFT_FLAGS[@]}" "$TASK_ROOT"/Sources/*.swift -o "$APP/Contents/MacOS/LingMinder" -lsqlite3
xcrun swiftc "${TASK_SWIFT_FLAGS[@]}" \
  "$TASK_ROOT/Sources/Core.swift" "$TASK_ROOT/Sources/CLIProtocol.swift" "$TASK_ROOT/Sources/CLISocket.swift" "$TASK_ROOT/CLI/main.swift" \
  -o "$APP/Contents/MacOS/lingminder-cli" -lsqlite3
xcrun strip -x "$APP/Contents/MacOS/LingMinder" "$APP/Contents/MacOS/lingminder-cli"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.ling99.LingMinder</string>
<key>CFBundleName</key><string>灵提醒</string>
<key>CFBundleDisplayName</key><string>灵提醒</string>
<key>CFBundleExecutable</key><string>LingMinder</string>
<key>CFBundleVersion</key><string>12</string>
<key>CFBundleShortVersionString</key><string>0.4.2</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>CFBundleIconFile</key><string>LingMinder</string>
<key>NSRemindersUsageDescription</key><string>仅同步你在灵提醒中创建的提醒与任务。</string>
<key>NSRemindersFullAccessUsageDescription</key><string>创建、更新并完成灵提醒绑定的 Apple 提醒事项，不导入其他项目。</string>
</dict></plist>
PLIST
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
TASK_FINAL_APP="$TASK_BUILD/灵提醒.app"
if [[ -e "$TASK_FINAL_APP" ]]; then
  mv "$TASK_FINAL_APP" "$TASK_STAGE/previous.app"
fi
if ! mv "$APP" "$TASK_FINAL_APP"; then
  if [[ -e "$TASK_STAGE/previous.app" ]]; then
    mv "$TASK_STAGE/previous.app" "$TASK_FINAL_APP"
  fi
  exit 1
fi
echo "$TASK_FINAL_APP"
