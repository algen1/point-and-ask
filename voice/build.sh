#!/bin/bash
# Builds PointAskVoice.app into ~/Library/Application Support/PointAsk/
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${OUT:-$HOME/Library/Application Support/PointAsk/PointAskVoice.app}"

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS"

# An old Command Line Tools install left a duplicate module.modulemap in
# /Library/Developer/CommandLineTools/usr/include/swift that breaks every build.
# Instead of deleting it (needs admin), hide it from the compiler with an overlay.
TMP="$(mktemp -d)"
: > "$TMP/empty.modulemap"
cat > "$TMP/overlay.yaml" <<YAML
{ "version": 0, "case-sensitive": "false",
  "roots": [ { "name": "/Library/Developer/CommandLineTools/usr/include/swift", "type": "directory",
               "contents": [ { "name": "module.modulemap", "type": "file",
                               "external-contents": "$TMP/empty.modulemap" } ] } ] }
YAML

swiftc -O -swift-version 5 \
  -vfsoverlay "$TMP/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$TMP/overlay.yaml" \
  -framework Cocoa -framework Speech -framework AVFoundation \
  "$HERE/PointAskVoice.swift" -o "$OUT/Contents/MacOS/PointAskVoice"

cat > "$OUT/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.pointask.voice</string>
  <key>CFBundleName</key><string>PointAskVoice</string>
  <key>CFBundleDisplayName</key><string>Point and Ask Voice</string>
  <key>CFBundleExecutable</key><string>PointAskVoice</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>Point and Ask listens to your voice during a call with Claude.</string>
  <key>NSSpeechRecognitionUsageDescription</key>
  <string>Point and Ask turns what you say into text for Claude.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$OUT"
echo "Built: $OUT"
