#!/bin/bash
# Builds GalleryLens for release, universal (Apple silicon and Intel), into build/release. It
# publishes nothing: uploading the .pkg and publishing the disk image are separate steps.
#   scripts/release.sh appstore   sandboxed, signed with Apple Distribution and the Mac App Store
#                                 profile, packed in a .pkg signed with Mac Installer Distribution
#   scripts/release.sh github     not sandboxed; signed with Developer ID, notarized and stapled,
#                                 in GalleryLens.dmg (also notarized and stapled), with its SHA-256
# VERSION (default 1.0) and BUILD (default: the UTC day and minute of the day, YYMMDD.M, so it only grows) name
# the release.
# Signing uses the keychain SIGNING_KEYCHAIN (~/Library/Keychains/gallerylens-signing.keychain-db),
# unlocked with SIGNING_DIR/keychain-password, and the profile in SIGNING_DIR (~/GalleryLensSigning).
# Notarizing uses the notarytool profile NOTARY_PROFILE (GalleryLens) stored in that keychain:
#   xcrun notarytool store-credentials GalleryLens --key <.p8> --key-id <id> --issuer <id> --keychain <keychain>
set -euo pipefail
cd "$(dirname "$0")/.."
MODE="${1:-}"
[[ $MODE == appstore || $MODE == github ]] || { echo "Usage: scripts/release.sh appstore|github" >&2; exit 2; }
VERSION="${VERSION:-1.0}"
BUILD="${BUILD:-}"
if [[ -z $BUILD ]]; then
    IFS=. read -r day hour minute <<< "$(date -u +%y%m%d.%H.%M)"
    BUILD="$day.$((10#$hour * 60 + 10#$minute))"
fi
SIGNING_DIR="${SIGNING_DIR:-$HOME/GalleryLensSigning}"
KEYCHAIN="${SIGNING_KEYCHAIN:-$HOME/Library/Keychains/gallerylens-signing.keychain-db}"
PROFILE="$SIGNING_DIR/GalleryLens_Mac_App_Store.provisionprofile"
NOTARY_PROFILE="${NOTARY_PROFILE:-GalleryLens}"
ID=com.mtikhomirov.gallerylens
OUT="build/release/$MODE"
APP="$OUT/GalleryLens.app"

swift build -c release --arch arm64 --arch x86_64 -Xswiftc -warnings-as-errors
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/GalleryLens"
rm -rf "$OUT" && mkdir -p "$OUT"
scripts/bundle.sh "$BIN" "$APP" "$ID" "$VERSION" "$BUILD"

# The toolchain, recorded as Xcode records it: App Store Connect checks it.
info="$APP/Contents/Info.plist"
xcode="$(xcodebuild -version | awk '/^Xcode/ {print $2}')"
IFS=. read -r major minor patch <<< "$xcode"
sdk="$(xcrun --sdk macosx --show-sdk-version)"
sdk_build="$(xcrun --sdk macosx --show-sdk-build-version)"
plutil -replace DTXcode -string "$major${minor:-0}${patch:-0}" "$info"
plutil -replace DTXcodeBuild -string "$(xcodebuild -version | awk '/^Build version/ {print $3}')" "$info"
plutil -replace DTSDKName -string "macosx$sdk" "$info"
plutil -replace DTSDKBuild -string "$sdk_build" "$info"
plutil -replace DTPlatformName -string macosx "$info"
plutil -replace DTPlatformVersion -string "$sdk" "$info"
plutil -replace DTPlatformBuild -string "$sdk_build" "$info"
plutil -replace DTCompiler -string com.apple.compilers.llvm.clang.1_0 "$info"
plutil -replace BuildMachineOSBuild -string "$(sw_vers -buildVersion)" "$info"
plutil -lint "$info"

# A signing identity in the keychain by the start of its name, as its full name; empty if none.
identity() {
    [[ -f "$KEYCHAIN" ]] || return 0
    security find-identity -v "$KEYCHAIN" | sed -n "s/^ *[0-9]*) [0-9A-F]* \"\\($1[^\"]*\\)\"$/\\1/p" | head -1
}
if [[ -f "$KEYCHAIN" ]]; then
    security unlock-keychain -p "$(cat "$SIGNING_DIR/keychain-password")" "$KEYCHAIN"
fi

if [[ $MODE == appstore ]]; then
    distribution="$(identity "Apple Distribution: ")"
    installer="$(identity "3rd Party Mac Developer Installer: ")"
    [[ -n $distribution && -n $installer && -f $PROFILE ]] || {
        echo "Needs Apple Distribution and Mac Installer Distribution in $KEYCHAIN, and $PROFILE" >&2; exit 1; }
    profile="$(security cms -D -i "$PROFILE")"
    team="$(plutil -extract TeamIdentifier.0 raw - <<< "$profile")"
    [[ "$(plutil -extract Entitlements.com\\.apple\\.application-identifier raw - <<< "$profile")" == "$team.$ID" ]] || {
        echo "$PROFILE isn't for $team.$ID" >&2; exit 1; }
    # The sandbox's entitlements, with the identifiers the profile grants.
    entitlements="$OUT/GalleryLens.entitlements"
    cp Release/GalleryLens.entitlements "$entitlements"
    plutil -insert 'com\.apple\.application-identifier' -string "$team.$ID" "$entitlements"
    plutil -insert 'com\.apple\.developer\.team-identifier' -string "$team" "$entitlements"
    cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
    codesign --force --options runtime --keychain "$KEYCHAIN" --sign "$distribution" \
        --entitlements "$entitlements" "$APP"
    codesign --verify --strict --deep "$APP"
    pkg="build/release/GalleryLens-$VERSION-$BUILD.pkg"
    productbuild --component "$APP" /Applications --keychain "$KEYCHAIN" --sign "$installer" "$pkg"
    pkgutil --check-signature "$pkg" | head -3
    echo "Built $pkg, for App Store Connect (not uploaded)"
else
    developer="$(identity "Developer ID Application: ")"
    [[ -n $developer ]] || { echo "Needs a Developer ID Application identity in $KEYCHAIN" >&2; exit 1; }
    # Notarized twice, the app and then its disk image, each with its ticket stapled, so either
    # opens offline. The credentials are the notarytool profile in the signing keychain.
    notarize() {
        local result
        result="$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --keychain "$KEYCHAIN" --wait)"
        echo "$result"
        grep -q "status: Accepted" <<< "$result"
    }
    codesign --force --options runtime --timestamp --keychain "$KEYCHAIN" --sign "$developer" "$APP"
    codesign --verify --strict --deep "$APP"
    ditto -c -k --keepParent "$APP" "$OUT/notarize.zip"
    notarize "$OUT/notarize.zip"
    rm "$OUT/notarize.zip"
    xcrun stapler staple "$APP"
    # The disk image: the app beside a link to Applications, to drag it onto. Unversioned, so
    # releases/latest/download/GalleryLens.dmg always names the newest.
    dmg="build/release/GalleryLens.dmg"
    stage="$OUT/dmg"
    rm -rf "$stage" "$dmg" && mkdir -p "$stage"
    ditto "$APP" "$stage/GalleryLens.app"
    ln -s /Applications "$stage/Applications"
    hdiutil create -quiet -volname GalleryLens -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$dmg"
    rm -rf "$stage"
    codesign --force --timestamp --keychain "$KEYCHAIN" --sign "$developer" "$dmg"
    notarize "$dmg"
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature "$dmg"
    (cd build/release && shasum -a 256 "$(basename "$dmg")" > "$(basename "$dmg").sha256")
    echo "Built $dmg, signed with Developer ID and notarized (not published)"
fi
