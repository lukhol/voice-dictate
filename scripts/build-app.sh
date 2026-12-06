#!/bin/bash
# Builds VoiceDictate.app (release) into ./build.
# Signs with SIGN_IDENTITY, else the "VoiceDictate Local" certificate if it is in the keychain, else ad hoc.
# Ad hoc signing changes with every build, and macOS then forgets the Accessibility permission.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
APP=build/VoiceDictate.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/VoiceDictate "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ] && security find-identity -p codesigning | grep -q '"VoiceDictate Local"'; then
  IDENTITY="VoiceDictate Local"
fi
codesign --force --options runtime --entitlements Resources/VoiceDictate.entitlements \
  --sign "${IDENTITY:--}" "$APP"
echo "Built $APP"
