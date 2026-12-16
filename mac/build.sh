#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
app=.build/Betterspot.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -O -parse-as-library -target "$(uname -m)-apple-macosx13.0" mac/*.swift -o "$app/Contents/MacOS/Betterspot"
cp probe/index.html "$app/Contents/Resources/"
swiftc -target "$(uname -m)-apple-macosx13.0" mac/tools/AppIcon.swift -o .build/app-icon
.build/app-icon
iconutil -c icns .build/Betterspot.iconset -o "$app/Contents/Resources/Betterspot.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Betterspot</string>
<key>CFBundleIdentifier</key><string>dev.betterspot.player</string>
<key>CFBundleName</key><string>Betterspot</string>
<key>CFBundleIconFile</key><string>Betterspot.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
codesign --force --sign - "$app"
