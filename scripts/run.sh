#!/bin/bash
set -euo pipefail
OPEN=1
folder=""
appearance=""
for arg in "$@"; do
    case "$arg" in
        --no-open) OPEN=0 ;;
        --light|--dark) appearance=$arg ;;
        -*) echo "Usage: scripts/run.sh [--no-open] [--light | --dark] [folder]" >&2; exit 2 ;;
        *) [[ -z "$folder" && -d "$arg" ]] || { echo "Expected one folder" >&2; exit 2; }
           folder="$(cd "$arg" && pwd -P)" ;;
    esac
done
cd "$(dirname "$0")/.."
APP="build/GalleryLens.app"
swift build -c release --arch arm64 -Xswiftc -warnings-as-errors
BIN="$(swift build -c release --arch arm64 --show-bin-path)/GalleryLens"

scripts/bundle.sh "$BIN" "$APP"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP"
if [[ $OPEN == 1 ]]; then
    if [[ -n "$appearance" ]]; then
        open -n "$APP" --args "$appearance" ${folder:+"$folder"}
    elif [[ -n "$folder" ]]; then
        open -a "$PWD/$APP" "$folder"
    else
        open "$APP"
    fi
fi
