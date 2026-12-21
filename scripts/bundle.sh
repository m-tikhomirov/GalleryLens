#!/bin/bash
# Makes the app bundle from a built binary: its Info.plist and icon, unsigned. run.sh,
# release.sh and sandbox-check.sh sign it as each needs.
# Usage: scripts/bundle.sh <binary> <app> [identifier] [version] [build]
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="$1"
APP="$2"
ID="${3:-com.mtikhomirov.gallerylens}"
VERSION="${4:-0.1.0}"
BUILD="${5:-1}"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/GalleryLens"

# Icon: the binary renders its own SwiftUI icon, then iconutil packs it.
ICONSET="$(dirname "$APP")/AppIcon.iconset"
ICON="$(dirname "$APP")/icon_1024.png"
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
"$BIN" --export-icon "$ICON"
for s in 16 32 128 256 512; do
  sips -z $s $s "$ICON" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$ICON" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>GalleryLens</string>
  <key>CFBundleDisplayName</key><string>GalleryLens</string>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleExecutable</key><string>GalleryLens</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>ITSAppUsesNonExemptEncryption</key><false/>
  <key>CFBundleDocumentTypes</key>
  <array><dict>
    <key>CFBundleTypeName</key><string>Folder</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key><array><string>public.folder</string></array>
  </dict><dict>
    <key>CFBundleTypeName</key><string>Photos, Videos, Music and Documents</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key><array>
      <string>public.image</string><string>public.movie</string><string>public.audio</string>
      <string>com.adobe.pdf</string><string>public.text</string><string>public.rtf</string>
      <string>public.presentation</string><string>public.spreadsheet</string>
      <string>com.apple.rtfd</string><string>com.apple.flat-rtfd</string>
      <string>com.apple.iwork.pages.sffpages</string><string>com.apple.iwork.pages.pages</string>
      <string>com.apple.iwork.keynote.sffkey</string><string>com.apple.iwork.keynote.key</string>
      <string>com.apple.iwork.numbers.sffnumbers</string><string>com.apple.iwork.numbers.numbers</string>
      <string>com.microsoft.word.doc</string><string>org.openxmlformats.wordprocessingml.document</string>
      <string>com.microsoft.excel.xls</string><string>org.openxmlformats.spreadsheetml.sheet</string>
      <string>com.microsoft.powerpoint.ppt</string><string>org.openxmlformats.presentationml.presentation</string>
      <string>public.3d-content</string><string>public.font</string><string>public.archive</string>
    </array>
  </dict></array>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

