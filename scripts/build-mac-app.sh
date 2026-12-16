#!/usr/bin/env bash
# Builds a proper macOS .app bundle ("Draft Helper.app") with stable bundle ID and Info.plist
# so macOS Accessibility & Screen Recording permissions attach cleanly in System Settings.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Draft Helper"
APP_BUNDLE="${1:-$ROOT/macos/build/$APP_NAME.app}"

cd "$ROOT/macos"
swift build -c release --product CommHarnessApp

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$ROOT/macos/.build/release/CommHarnessApp" "$APP_BUNDLE/Contents/MacOS/CommHarnessApp"

cat > "$APP_BUNDLE/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>CommHarnessApp</string>
  <key>CFBundleIdentifier</key>
  <string>com.commharness.drafthelper</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Draft Helper</string>
  <key>CFBundleDisplayName</key>
  <string>Draft Helper</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.2.0</string>
  <key>CFBundleVersion</key>
  <string>2</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSAccessibilityUsageDescription</key>
  <string>Draft Helper reads active chat composers in Slack/Discord to offer subtle pre-send tone checks and burst buffering.</string>
  <key>NSScreenCaptureUsageDescription</key>
  <string>Draft Helper runs on-device Apple Vision OCR in memory to read active chat rooms proactively. No screenshots are saved or uploaded.</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_BUNDLE"
echo "Built macOS bundle: $APP_BUNDLE"
echo "To install into /Applications, run:"
echo "  cp -R \"$APP_BUNDLE\" \"/Applications/$APP_NAME.app\""
