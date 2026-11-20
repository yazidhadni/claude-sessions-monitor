#!/bin/bash
# Wrap the app executable into a minimal menu-bar .app bundle (ad-hoc signed).
#   Scripts/bundle-app.sh <build-dir>
set -euo pipefail
OUT="$1"
# Inside a *.noindex folder so Spotlight never lists this build copy: only the installed
# ~/Applications/ClaudeSessionsMonitor.app should come up for Cmd+Space.
APP="$OUT/app.noindex/ClaudeSessionsMonitor.app"
rm -rf "$OUT/ClaudeSessionsMonitor.app"  # pre-.noindex location, still indexed if left behind
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$OUT/ClaudeSessionsMonitor" "$APP/Contents/MacOS/ClaudeSessionsMonitor"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Claude Sessions Monitor</string>
    <key>CFBundleDisplayName</key><string>Claude Sessions Monitor</string>
    <key>CFBundleIdentifier</key><string>com.yazidhadni.claude-sessions-monitor</string>
    <key>CFBundleExecutable</key><string>ClaudeSessionsMonitor</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSAppleEventsUsageDescription</key><string>Used to bring the right Terminal tab to the front when you click "Jump".</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "  (codesign skipped)"
