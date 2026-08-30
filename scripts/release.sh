#!/bin/zsh
# Builds, signs, notarizes, and staples a distributable zip of Claude Notch.
#
# One-time setup (needs an app-specific password from account.apple.com
# and your Team ID from developer.apple.com/account → Membership):
#   xcrun notarytool store-credentials claude-notch-notary \
#       --apple-id you@example.com --team-id XXXXXXXXXX
#
# Then:  ./scripts/release.sh
set -euo pipefail
cd "$(dirname "$0")/.."

PROFILE="claude-notch-notary"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
APP="build/Claude Notch.app"
ZIP="build/Claude-Notch-${VERSION}.zip"

IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/Developer ID Application/{print $2; exit}')
if [ -z "${IDENTITY}" ]; then
    echo "error: no 'Developer ID Application' certificate found." >&2
    echo "Create one in Xcode → Settings → Accounts → Manage Certificates." >&2
    exit 1
fi

./build.sh

echo "Submitting for notarization (usually 1-5 minutes)…"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait

echo "Stapling ticket…"
xcrun stapler staple "$APP"

# Re-zip the stapled app: this is the file to distribute.
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo ""
echo "Distributable: $ZIP"
echo "Recipients unzip and drag 'Claude Notch.app' into /Applications."
