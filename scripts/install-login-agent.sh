#!/usr/bin/env bash
# Installs a macOS LaunchAgent so Draft Helper starts silently in the background on login.
# Run with --uninstall to remove it cleanly.
set -euo pipefail

LABEL="com.commharness.drafthelper"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
APP_BIN="/Applications/Draft Helper.app/Contents/MacOS/CommHarnessApp"

if [[ "${1:-}" == "--uninstall" ]]; then
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  rm -f "$PLIST"
  echo "Removed LaunchAgent: $PLIST"
  exit 0
fi

if [[ ! -x "$APP_BIN" ]]; then
  echo "ERROR: $APP_BIN not found. Run scripts/build-mac-app.sh and install Draft Helper.app into /Applications first." >&2
  exit 1
fi

mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs/CommHarness"

cat > "$PLIST" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$APP_BIN</string>
    <string>--background</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>$HOME/Library/Logs/CommHarness/stdout.log</string>
  <key>StandardErrorPath</key>
  <string>$HOME/Library/Logs/CommHarness/stderr.log</string>
</dict>
</plist>
PLIST

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Installed and started LaunchAgent: $PLIST"
echo "Draft Helper will now start silently in the background on login."
