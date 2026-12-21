#!/bin/bash
# The App Store build's sandbox, checked out of sight. A debug build, bundled as "GalleryLens
# Check" (an identifier and container of its own) and signed ad hoc with the release's
# entitlements, runs twice through Launch Services, hidden and in the background, as the
# harness (GALLERYLENS_ACCESS, Sources/GalleryLens/Harness/HarnessRun+Access.swift):
#   grant   opened on a copy of the fixtures' Sample folder, as Finder opens one: it reads the
#           folder and remembers it, with its bookmark;
#   reopen  opened on nothing: the folder is refused without the bookmark; a folder inside it is
#           read through that bookmark alone; the folder is refused again once that access is
#           gone; then the folder is read through its bookmark.
# Usage: scripts/sandbox-check.sh [fixtures folder made by scripts/fixtures.swift]
# Without one, the check makes its own once, in build/check/fixtures.
set -euo pipefail
cd "$(dirname "$0")/.."
ID=com.mtikhomirov.gallerylens.check
APP="$PWD/build/check/GalleryLens Check.app"
mkdir -p build/check
if [[ $# -gt 0 ]]; then
    FIXTURES="$1"
    [[ -d "$FIXTURES/Sample" ]] || { echo "No Sample folder in $FIXTURES" >&2; exit 2; }
else
    # The check's own fixtures, made once, in a folder only it uses.
    FIXTURES=build/check/fixtures
    if [[ ! -d "$FIXTURES/Sample" ]]; then
        swiftc -O scripts/fixtures.swift -o build/check/fixtures-gen
        build/check/fixtures-gen "$FIXTURES"
    fi
fi
# The logs start in the check's container: Launch Services connects a sandboxed app's output
# only to a file it may write. Each is copied to build/check after its run.
CONTAINER="$HOME/Library/Containers/$ID/Data/tmp"
swift build
mkdir -p build/check
scripts/bundle.sh "$(swift build --show-bin-path)/GalleryLens" "$APP" "$ID"
codesign --force --sign - --entitlements Release/GalleryLens.entitlements "$APP"
codesign -d --entitlements - "$APP" 2>/dev/null | grep -q com.apple.security.app-sandbox
# The Sample files, copied into a new folder outside Documents, Desktop and Downloads (so no
# privacy prompt can show), with one photo in a folder inside and a folder its permissions
# close; removed however the check ends.
COPY="$(mktemp -d /private/tmp/gallerylens-access-check.XXXXXX)"
trap 'chmod -R u+rwx "${COPY:?}"; rm -rf "${COPY:?}"' EXIT
mkdir -p "$COPY/Sample/Nested" "$COPY/Sample/Locked"
find "$FIXTURES/Sample" -maxdepth 1 -type f -exec cp {} "$COPY/Sample/" \;
cp "$FIXTURES/Sample/still1.jpg" "$COPY/Sample/Nested/"
chmod 000 "$COPY/Sample/Locked"
mkdir -p "$CONTAINER"
for step in grant reopen; do
    log="$CONTAINER/access-$step.log"
    : > "$log"
    open -W -n -g -j -o "$log" --stderr "$log" \
        --env GALLERYLENS_SNAPSHOTS="$CONTAINER/access" --env GALLERYLENS_ACCESS=$step \
        -a "$APP" $([[ $step == grant ]] && echo "$COPY/Sample")
    cp "$log" build/check/
    cat "$log"
    grep -q "Access $step passed" "$log"
done
echo "Sandbox check passed"
