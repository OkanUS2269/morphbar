#!/bin/zsh
# Baut Taskleiste.app aus den Swift-Quellen.
set -e
cd "$(dirname "$0")"
APP="build/Taskleiste.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
  -framework AppKit -framework SwiftUI -framework IOKit -framework ServiceManagement -framework ApplicationServices \
  -framework CoreWLAN -framework CoreLocation -framework IOBluetooth -framework ScreenCaptureKit -framework CoreGraphics \
  Sources/*.swift -o "$APP/Contents/MacOS/Taskleiste"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Taskleiste</string>
  <key>CFBundleDisplayName</key><string>Taskleiste</string>
  <key>CFBundleIdentifier</key><string>local.taskleiste</string>
  <key>CFBundleExecutable</key><string>Taskleiste</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Für Neustart, Herunterfahren und Abmelden aus dem Startmenü.</string>
  <key>NSLocationUsageDescription</key><string>macOS gibt den Namen des WLAN-Netzwerks nur mit Ortungsdiensten frei. Der Standort selbst wird nicht verwendet.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>macOS gibt den Namen des WLAN-Netzwerks nur mit Ortungsdiensten frei. Der Standort selbst wird nicht verwendet.</string>
  <key>NSBluetoothAlwaysUsageDescription</key><string>Zum Anzeigen und Verbinden deiner Bluetooth-Geräte in den Schnelleinstellungen.</string>
</dict>
</plist>
PLIST

# App-Icon (neu erzeugen: swiftc tools/make_icon.swift -o /tmp/mi && /tmp/mi /tmp/AppIcon.iconset && iconutil -c icns /tmp/AppIcon.iconset -o Resources/AppIcon.icns)
if [ -f Resources/AppIcon.icns ]; then cp Resources/AppIcon.icns "$APP/Contents/Resources/"; fi

codesign --force --deep --sign - --identifier local.taskleiste -r='designated => identifier "local.taskleiste"' "$APP"
echo "Fertig: $(pwd)/$APP"
