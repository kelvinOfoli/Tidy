#!/usr/bin/env bash
# Builds build/StayPut.app.
#
# macOS ties Accessibility and Screen Recording permission to the app's code signature.
# With the default ad-hoc signature, every rebuild counts as a new app and you have to
# turn the permissions on again. Sign with a real identity to avoid that:
#   SIGN_IDENTITY="Apple Development: Your Name (TEAMID)" scripts/build-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/StayPut"
APP=build/StayPut.app

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/StayPut"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# SIGN_IDENTITY, else the one saved in scripts/.signing-identity (not committed), else ad-hoc.
if [ -z "${SIGN_IDENTITY:-}" ] && [ -f scripts/.signing-identity ]; then
  SIGN_IDENTITY="$(cat scripts/.signing-identity)"
fi
IDENTITY="${SIGN_IDENTITY:--}"
codesign --force --options runtime --sign "$IDENTITY" "$APP"
if [ "$IDENTITY" = "-" ]; then
  echo "Signed ad-hoc. Set SIGN_IDENTITY to keep permissions across rebuilds."
fi
echo "Built $APP"
