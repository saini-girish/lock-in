#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install || true
  echo 'Install Apple Command Line Tools, then run this installer again.'
  exit 1
fi
APP="$HOME/Applications/Lock-in.app"
BUILD=$(mktemp -d)
trap 'rm -rf "$BUILD"' EXIT
mkdir -p "$BUILD/Lock-in.app/Contents/MacOS"
xcrun swiftc -swift-version 5 -parse-as-library -O -target "$(uname -m)-apple-macos13.0" LockIn.swift -o "$BUILD/Lock-in.app/Contents/MacOS/LockIn"
cat > "$BUILD/Lock-in.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.lockin.study</string>
<key>CFBundleExecutable</key><string>LockIn</string>
<key>CFBundleName</key><string>Lock-in</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.5</string>
<key>CFBundleVersion</key><string>6</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$BUILD/Lock-in.app"
mkdir -p "$HOME/Applications"
if pgrep -x LockIn >/dev/null; then echo 'End your session and quit Lock-in before reinstalling.'; exit 1; fi
rm -rf "$APP"
ditto "$BUILD/Lock-in.app" "$APP"
open "$APP"
echo 'Installed. Complete the Focus and Shortcuts setup in README.txt.'
