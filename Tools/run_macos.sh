#!/usr/bin/env bash
# Build and launch the native macOS Meteora Music app.
#
# Usage:
#   ./Tools/run_macos.sh                  # Debug build, opens the app
#   METEORA_MAC_CONFIGURATION=Release ./Tools/run_macos.sh
#
# For local test automation in a Debug build you can pass credentials through
# the environment; the executable is launched directly so it receives them:
#   METEORA_SERVER=http://127.0.0.1:8096 METEORA_USER=thomas METEORA_PASS=test \
#     ./Tools/run_macos.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CONFIG="${METEORA_MAC_CONFIGURATION:-Debug}"
DERIVED="${METEORA_MAC_DERIVED_DATA:-build/mac}"
TEAM="${DEVELOPMENT_TEAM:-7K3SZYVUGU}"
ARCH="$(uname -m)"
[ "$ARCH" = "x86_64" ] && DEST_ARCH="x86_64" || DEST_ARCH="arm64"

if [ -n "${METEORA_SERVER:-}" ]; then
  echo "==> Building Meteora Music ($CONFIG, $DEST_ARCH) with local test credentials"
else
  echo "==> Building Meteora Music ($CONFIG, $DEST_ARCH)"
fi
xcodebuild \
  -project MeteoraMusic.xcodeproj \
  -scheme MeteoraMusicMac \
  -configuration "$CONFIG" \
  -destination "platform=macOS,arch=$DEST_ARCH" \
  -derivedDataPath "$DERIVED" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$TEAM" \
  CODE_SIGN_STYLE=Automatic \
  OTHER_SWIFT_FLAGS=-disable-sandbox \
  build

APP="$DERIVED/Build/Products/$CONFIG/MeteoraMusicMac.app"
if [ ! -d "$APP" ]; then
  echo "Build finished but $APP was not found." >&2
  exit 1
fi

echo "==> Launching $APP"
if [ -n "${METEORA_SERVER:-}" ]; then
  exec env \
    METEORA_SERVER="${METEORA_SERVER:-}" \
    METEORA_USER="${METEORA_USER:-}" \
    METEORA_PASS="${METEORA_PASS:-}" \
    "$APP/Contents/MacOS/MeteoraMusicMac"
fi
open "$APP"
