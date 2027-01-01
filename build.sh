#!/bin/zsh
# Baut Morphbar.app aus den Swift-Quellen. Die Kennung bleibt local.taskleiste, damit Einstellungen und Berechtigungen gelten.
#   ./build.sh                      für diesen Mac nach build/
#   ARCH=arm64 ./build.sh           für Macs mit Apple-Chip nach build/arm64/ (x86_64 für Intel)
#   ORIGINALS=0 ./build.sh          ohne die privaten Original-Logos, nach build/…-eigene/
set -e
cd "$(dirname "$0")"
HOST="$(uname -m)"
ARCH="${ARCH:-$HOST}"
ORIGINALS="${ORIGINALS:-1}"
OUT="build"
[ "$ARCH" = "$HOST" ] || OUT="build/$ARCH"
[ "$ORIGINALS" = 1 ] || OUT="build/$ARCH-eigene"
APP="$OUT/Morphbar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -target "$ARCH-apple-macos14.0" \
  -framework AppKit -framework SwiftUI -framework IOKit -framework ServiceManagement -framework ApplicationServices \
  -framework CoreWLAN -framework CoreLocation -framework IOBluetooth -framework ScreenCaptureKit -framework CoreGraphics \
  Sources/*.swift -o "$APP/Contents/MacOS/Morphbar"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>

  <key>CFBundleName</key><string>Morphbar</string>
  <key>CFBundleDisplayName</key><string>Morphbar</string>
  <key>CFBundleIdentifier</key><string>local.taskleiste</string>
  <key>CFBundleExecutable</key><string>Morphbar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Für Neustart, Herunterfahren und Abmelden aus dem Startmenü.</string>
  <key>NSLocationUsageDescription</key><string>Für den Namen des WLAN-Netzwerks und das Wetter am aktuellen Ort (auf etwa 1 km gerundet).</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>Für den Namen des WLAN-Netzwerks und das Wetter am aktuellen Ort (auf etwa 1 km gerundet).</string>
  <key>NSDesktopFolderUsageDescription</key><string>Um die Ordner dort passend zum gewählten Stil zu färben.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>Um die Ordner dort passend zum gewählten Stil zu färben.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>Um die Ordner dort passend zum gewählten Stil zu färben.</string>
  <key>NSBluetoothAlwaysUsageDescription</key><string>Zum Anzeigen und Verbinden deiner Bluetooth-Geräte in den Schnelleinstellungen.</string>
</dict>
</plist>
PLIST

# Übersetzungen: macOS wählt die Sprache, ohne passende gilt Englisch
cp -R Resources/Languages/*.lproj "$APP/Contents/Resources/"

# App-Icon (neu erzeugen: swiftc tools/make_icon.swift -o /tmp/mi && /tmp/mi /tmp/AppIcon.iconset && iconutil -c icns /tmp/AppIcon.iconset -o Resources/AppIcon.icns)
if [ -f Resources/AppIcon.icns ]; then cp Resources/AppIcon.icns "$APP/Contents/Resources/"; fi
# Original-Logos (nur für den privaten Gebrauch, siehe .gitignore)
if [ "$ORIGINALS" = 1 ]; then
if [ -d Logos ]; then cp Logos/*.svg Logos/*.png "$APP/Contents/Resources/" 2>/dev/null || true; fi
rm -rf "$APP/Contents/Resources/AppIcons"
if [ -d Logos/apps ]; then cp -R Logos/apps "$APP/Contents/Resources/AppIcons"; fi
if [ -d Logos/win7 ]; then cp -R Logos/win7 "$APP/Contents/Resources/Win7"; fi
if [ -d Logos/xpui ]; then cp -R Logos/xpui "$APP/Contents/Resources/XP"; fi
if [ -d Logos/look ]; then cp -R Logos/look "$APP/Contents/Resources/Look"; fi
if [ -d Logos/fonts ]; then cp -R Logos/fonts "$APP/Contents/Resources/Fonts"; fi
fi

codesign --force --deep --sign - --identifier local.taskleiste -r='designated => identifier "local.taskleiste"' "$APP"
echo "Fertig: $(pwd)/$APP"
