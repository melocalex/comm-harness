#!/usr/bin/env bash
# Builds a proper macOS .app bundle ("CGuard.app") with stable bundle ID and Info.plist
# Ad-hoc signing is build-specific. Reuse a signing certificate for installed updates.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="CGuard"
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
  <key>CFBundleIconFile</key>
  <string>CGuard.icns</string>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>CommHarnessApp</string>
  <key>CFBundleIdentifier</key>
  <string>com.commharness.cguard</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>CGuard</string>
  <key>CFBundleDisplayName</key>
  <string>CGuard</string>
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
  <string>CGuard reads active chat composers in Slack/Discord to offer subtle pre-send tone checks and burst buffering.</string>
  <key>NSScreenCaptureUsageDescription</key>
  <string>CGuard runs on-device Apple Vision OCR in memory to read active chat rooms proactively. No screenshots are saved or uploaded.</string>
</dict>
</plist>
PLIST

icons="$(mktemp -d)/CGuard.iconset"
mkdir "$icons"
swift "$ROOT/scripts/icon.swift" "$icons"
iconutil -c icns "$icons" -o "$APP_BUNDLE/Contents/Resources/CGuard.icns"
identity="${CGUARD_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identities="$(security find-identity -v -p codesigning | awk '/"Apple Development: |"Developer ID Application: / {print $2}')"
  if [[ -n "$identities" && "$identities" != *$'\n'* ]]; then
    identity="$identities"
  else
    echo "No unique signing identity. Set CGUARD_SIGN_IDENTITY to reuse a certificate. Ad-hoc updates may require new Accessibility approval." >&2
    identity="-"
  fi
fi
codesign --force --sign "$identity" "$APP_BUNDLE"
codesign --verify --strict "$APP_BUNDLE"
echo "Built macOS bundle: $APP_BUNDLE"
echo "To install into /Applications, run:"
echo "  cp -R \"$APP_BUNDLE\" \"/Applications/$APP_NAME.app\""
