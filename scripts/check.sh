#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift test --arch arm64 -Xswiftc -warnings-as-errors
for script in scripts/*.sh; do bash -n "$script"; done
scripts/run.sh --no-open
info="build/GalleryLens.app/Contents/Info.plist"
plutil -lint "$info"
test -s "build/GalleryLens.app/Contents/Resources/AppIcon.icns"
test "$(plutil -extract CFBundleIdentifier raw "$info")" = com.mtikhomirov.gallerylens
test "$(plutil -extract CFBundleDocumentTypes.0.LSItemContentTypes.0 raw "$info")" = public.folder
test "$(plutil -extract CFBundleDocumentTypes.0.LSHandlerRank raw "$info")" = Alternate
test "$(plutil -extract CFBundleDocumentTypes.0.CFBundleTypeRole raw "$info")" = Viewer
