#!/bin/bash
# Builds Goggle Room (the room manager app) as .build/GoggleRoom.app and, with --open, opens it.
# Signed with the first Apple Development identity found, so Screen Recording permission survives rebuilds
# (ad-hoc signing changes the app's identity at every build and macOS asks again).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product GoggleRoom
app=.build/GoggleRoom.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp .build/release/GoggleRoom "$app/Contents/MacOS/GoggleRoom"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Goggle Room</string>
  <key>CFBundleDisplayName</key><string>Goggle Room</string>
  <key>CFBundleIdentifier</key><string>com.overlapfpv.goggleroom</string>
  <key>CFBundleExecutable</key><string>GoggleRoom</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

identity=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ { print $2; exit }')
codesign --force --sign "${identity:--}" "$app"
echo "built $app (signed: ${identity:-ad-hoc})"
if [[ "${1:-}" == "--open" ]]; then open "$app"; fi
