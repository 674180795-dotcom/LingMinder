#!/bin/zsh
set -euo pipefail
TASK_ROOT=${0:A:h:h}
TASK_SOURCE=${1:-$TASK_ROOT/Sources}
TASK_QA=${LINGMINDER_WIDGET_QA_ROOT:-/private/tmp/LingMinder-hit-qa}
TASK_APP="$TASK_QA/LingMinder Hit QA.app"
mkdir -p "$TASK_APP/Contents/MacOS"
# Keep the actual delegate; substitute only the test executable's entry point.
sed '/^@main struct LingMinderApp/,$d' "$TASK_SOURCE/App.swift" > "$TASK_QA/AppDelegate.swift"
TASK_FILES=("$TASK_SOURCE"/*.swift)
TASK_FILES=("${(@)TASK_FILES:#$TASK_SOURCE/App.swift}")
TASK_FILES=("${(@)TASK_FILES:#$TASK_SOURCE/WidgetInteraction.swift}")
# Inject only the hardware pointer input. Rendering and hit/capture policy stay intact.
sed 's/NSEvent.mouseLocation/HitPointer.location/g' "$TASK_SOURCE/WidgetInteraction.swift" > "$TASK_QA/WidgetInteraction.swift"
xcrun swiftc -g -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk -target arm64-apple-macos14.0 -swift-version 5 -module-cache-path /private/tmp/lingminder-swift-cache "$TASK_QA/AppDelegate.swift" "$TASK_QA/WidgetInteraction.swift" "${TASK_FILES[@]}" "$TASK_ROOT/Tests/WidgetHitTests.swift" -lsqlite3 -o "$TASK_APP/Contents/MacOS/HitQA"
xcrun swiftc -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk -target arm64-apple-macos14.0 -swift-version 5 -module-cache-path /private/tmp/lingminder-swift-cache "$TASK_SOURCE/Core.swift" "$TASK_SOURCE/CLIProtocol.swift" "$TASK_SOURCE/CLISocket.swift" "$TASK_ROOT/CLI/main.swift" -lsqlite3 -o "$TASK_APP/Contents/MacOS/lingminder-cli"
cat > "$TASK_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.ling99.LingMinder.hit-qa</string>
<key>CFBundleName</key><string>LingMinder Hit QA</string>
<key>CFBundleExecutable</key><string>HitQA</string>
<key>LingMinderTestProfile</key><string>ui024</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
codesign --force --deep --sign - "$TASK_APP"
echo "$TASK_APP"

TASK_HOST="$TASK_QA/Space Host.app"
mkdir -p "$TASK_HOST/Contents/MacOS"
xcrun swiftc -parse-as-library -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk -target arm64-apple-macos14.0 -swift-version 5 -module-cache-path /private/tmp/lingminder-swift-cache "$TASK_ROOT/Tests/SpaceHost.swift" -o "$TASK_HOST/Contents/MacOS/SpaceHost"
cat > "$TASK_HOST/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.ling99.LingMinder.space-host</string>
<key>CFBundleName</key><string>LingMinder Space QA Host</string>
<key>CFBundleExecutable</key><string>SpaceHost</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
codesign --force --sign - "$TASK_HOST"
