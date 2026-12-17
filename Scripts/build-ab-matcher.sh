#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SRC_DIR="$ROOT_DIR/Tools/HeadphoneABMatcher"
APP_DIR="$ROOT_DIR/build/HeadphoneABMatcher.app"
BIN_DIR="$APP_DIR/Contents/MacOS"
RES_DIR="$APP_DIR/Contents/Resources"

mkdir -p "$BIN_DIR" "$RES_DIR"

echo "Generating AppIcon.icns (AudioStage Coral-Red style)..."
swift "$SRC_DIR/generate-ab-icon.swift"
cp -f "$SRC_DIR/AppIcon.icns" "$RES_DIR/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>HeadphoneABMatcher</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.audiostage.headphone-ab-matcher</string>
  <key>CFBundleName</key>
  <string>HeadphoneABMatcher</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.4</string>
  <key>LSMinimumSystemVersion</key>
  <string>15.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

echo "Compiling HeadphoneABMatcher (Release)..."
swiftc -O \
  -target arm64-apple-macosx15.0 \
  -parse-as-library \
  "$SRC_DIR/ZLPresetParser.swift" \
  "$SRC_DIR/AudioEngine.swift" \
  "$SRC_DIR/HeadphoneABMatcherApp.swift" \
  -framework SwiftUI \
  -framework AppKit \
  -framework AudioToolbox \
  -framework CoreAudio \
  -framework AVFAudio \
  -framework UniformTypeIdentifiers \
  -o "$BIN_DIR/HeadphoneABMatcher"

codesign --force --sign - "$APP_DIR" >/dev/null 2>&1 || true
touch "$APP_DIR"
echo "Built: $APP_DIR"
