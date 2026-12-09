#!/bin/zsh
set -euo pipefail
TASK_ROOT=${0:A:h:h}
TASK_APP="$TASK_ROOT/build/灵提醒.app"
TASK_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$TASK_APP/Contents/Info.plist")
TASK_STAGE=$(mktemp -d /private/tmp/LingMinder-package.XXXXXX)
trap 'rm -rf "$TASK_STAGE"' EXIT
codesign --verify --deep --strict "$TASK_APP"
mkdir "$TASK_STAGE/LingMinder"
for TASK_ENTRY in .gitignore CLI Sources Tests Scripts Resources README.md DESIGN.md FEATURES.md VERIFICATION.md HANDOFF.md; do
    ditto --norsrc --noextattr --noqtn "$TASK_ROOT/$TASK_ENTRY" "$TASK_STAGE/LingMinder/$TASK_ENTRY"
done
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$TASK_APP" "$TASK_STAGE/LingMinder-$TASK_VERSION-arm64.zip"
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$TASK_STAGE/LingMinder" "$TASK_STAGE/LingMinder-$TASK_VERSION-source.zip"
mkdir -p "$TASK_ROOT/dist"
mv "$TASK_STAGE"/LingMinder-"$TASK_VERSION"-*.zip "$TASK_ROOT/dist/"
