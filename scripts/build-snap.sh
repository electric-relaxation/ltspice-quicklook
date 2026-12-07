#!/bin/zsh
# Builds the LTspiceSnap development helper outside iCloud Drive.
set -euo pipefail
cd "${0:A:h}/.."
APP=~/Library/Developer/LTspiceQuickLook/LTspiceSnap.app
mkdir -p "$APP/Contents/MacOS"
swiftc -O Tools/LTspiceSnap/main.swift -o "$APP/Contents/MacOS/LTspiceSnap"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.jmatlick.LTspiceSnap</string>
  <key>CFBundleName</key><string>LTspiceSnap</string>
  <key>CFBundleExecutable</key><string>LTspiceSnap</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
codesign --force --sign "Apple Development: jakematlick@gmail.com" "$APP"
echo "$APP"
