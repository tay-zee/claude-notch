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
[ -f "AppIcon.icns" ] && cp "AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# Prefer a real signing identity (keeps Keychain "Always Allow" stable across
# rebuilds); fall back to ad-hoc when none is installed.
IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/Developer ID Application|Apple Development/{print $2; exit}')
if [ -n "${IDENTITY}" ]; then
    # Hardened runtime + secure timestamp: required for notarization,
    # harmless for local use.
    codesign --force --options runtime --timestamp -s "$IDENTITY" "$APP" >/dev/null 2>&1
    echo "Signed with: $IDENTITY"
else
    codesign --force -s - "$APP" >/dev/null 2>&1
    echo "Signed ad-hoc (install an Apple Development cert for a stable signature)"
fi

echo "Built: $APP"

# ./build.sh --install  →  replace the copy in /Applications and relaunch it
if [ "${1:-}" = "--install" ]; then
    DEST="/Applications/Claude Notch.app"
    pkill -x ClaudeNotch 2>/dev/null || true
    sleep 1
    rm -rf "$DEST"
    cp -R "$APP" "$DEST"
    open "$DEST"
    echo "Installed and launched: $DEST"
else
    echo "Run:   open \"$APP\"   (or ./build.sh --install to update /Applications)"
fi
