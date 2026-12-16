#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=.build/Betterspot.app
tag=${1-}
if (( $# )); then
  if [[ $# != 1 || ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo 'Usage: bash mac/build.sh [vMAJOR.MINOR.PATCH]' >&2
    exit 1
  fi
  mkdir -p .build
  stage=$(mktemp -d .build/release.XXXXXX)
  trap 'rm -rf "$stage"' EXIT
  app="$stage/Betterspot.app"
fi

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
binary="$app/Contents/MacOS/Betterspot"
compile() {
  swiftc -O -parse-as-library -target "$1-apple-macosx13.0" mac/*.swift -o "$2"
}
if [[ -n "$tag" ]]; then
  compile arm64 "$stage/arm64"
  compile x86_64 "$stage/x86_64"
  lipo -create "$stage/arm64" "$stage/x86_64" -output "$binary"
  lipo "$binary" -verify_arch arm64 x86_64
else
  compile "$(uname -m)" "$binary"
fi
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
if [[ -n "$tag" ]]; then
  plutil -insert CFBundleShortVersionString -string "${tag#v}" "$app/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "${tag#v}" "$app/Contents/Info.plist"
fi
codesign --force --sign - "$app"
if [[ -n "$tag" ]]; then
  codesign --verify --strict --all-architectures "$app"
  archive="Betterspot-$tag-macOS.zip"
  ditto -c -k --keepParent "$app" "$stage/$archive"
  mv "$stage/$archive" ".build/$archive"
  (cd .build && shasum -a 256 "$archive" > "$archive.sha256")
fi
