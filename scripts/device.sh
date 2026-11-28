#!/usr/bin/env bash
# Build Starfall and install + launch it on the connected iPhone (USB or paired Wi-Fi).
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
set -euo pipefail
cd "$(dirname "$0")/.."
command -v xcodegen >/dev/null && xcodegen generate >/dev/null

# CoreDevice id of an iPhone whose state is connected/available (not "unavailable").
CORE=$(xcrun devicectl list devices 2>/dev/null | awk '/iPhone/ && ($4 == "connected" || $4 == "available") {print $3; exit}' || true)
UDID=$(xcodebuild -project Starfall.xcodeproj -scheme Starfall -showdestinations 2>/dev/null \
  | grep -E "platform:iOS, arch" | grep -v Simulator | sed -E 's/.*id:([^,]+),.*/\1/' | head -1 || true)
if [ -z "$CORE" ] || [ -z "$UDID" ]; then
  echo "No iPhone reachable: plug it in, unlock it, and trust this Mac."
  exit 1
fi

xcodebuild -project Starfall.xcodeproj -scheme Starfall -destination "id=$UDID" \
  -derivedDataPath build/dd -allowProvisioningUpdates build -quiet
xcrun devicectl device install app --device "$CORE" build/dd/Build/Products/Debug-iphoneos/Starfall.app >/dev/null
echo "Installed on iPhone."
if xcrun devicectl device process launch --device "$CORE" com.xnicky82.starfall >/dev/null 2>&1; then
  echo "Launched."
else
  echo "Not launched (phone locked?). Tap the Starfall icon."
fi
