# GalleryLens

![The gallery: a directory's photos and videos grouped by day](screenshots/gallery.jpg)

![A Live Photo open, with the dock below it](screenshots/live-photo.jpg)

A photo and video viewer for macOS that turns any directory into a gallery. Photos, videos and Live
Photos float in depth, grouped by day, and the window takes its light from the picture in focus.

## Install

Requires macOS 26 or later.

Download [GalleryLens.dmg](https://github.com/m-tikhomirov/GalleryLens/releases/latest/download/GalleryLens.dmg), open
it and drag GalleryLens to Applications.

Or paste into Terminal:

```bash
u=https://github.com/m-tikhomirov/GalleryLens/releases/latest/download/GalleryLens.dmg && cd "$(mktemp -d)" && curl -fsSL -O "$u" -O "$u.sha256" && shasum -a 256 -c GalleryLens.dmg.sha256 && hdiutil attach -quiet -nobrowse -mountpoint dmg GalleryLens.dmg && ditto dmg/GalleryLens.app /Applications/GalleryLens.app && hdiutil detach -quiet dmg && open /Applications/GalleryLens.app
```

## Features

- Any directory becomes a gallery, grouped by the day each photo was taken
- Live Photos, HDR photos and videos, documents and music
- Sort by date taken, date added, name, type or size
- Full screen, zoom and slideshows, with the keyboard or a trackpad
- Capture details: time, camera, lens, exposure and location
- Delete with ⌫, the right-click menu or the dock: items go to the Trash
- Nothing else changes your files; no network connections, no data collected ([privacy](PRIVACY.md))

## Build from source

Requires Xcode 26 or later.

```bash
scripts/run.sh    # build and open the app
swift test        # run the tests
```

## License

All rights reserved; see [LICENSE](LICENSE). You may build GalleryLens for your own use, but not
distribute it or apps derived from it.
