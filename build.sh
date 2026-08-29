#!/bin/zsh
# Builds Claude Notch and assembles a runnable .app bundle in ./build.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="build/Claude Notch.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/ClaudeNotch" "$APP/Contents/MacOS/ClaudeNotch"
cp "Info.plist" "$APP/Contents/Info.plist"
codesign --force -s - "$APP" >/dev/null 2>&1

echo "Built: $APP"
echo "Run:   open \"$APP\""
