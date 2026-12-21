# GalleryLens privacy policy

GalleryLens collects no data.

- GalleryLens itself makes no network connections. It has no accounts, analytics, advertising
  or tracking.
- What you hand to another app goes where you send it. Share, Copy and dragging pass an item's
  files: for a Live Photo, both its photo and its video, with sound. Show in Maps passes a
  photo's coordinates to Maps, and Open With passes the one file to the app you choose.
  GalleryLens does none of this unless you ask.
- It reads the directories you open. The only change it makes to them is the one you ask for:
  what you delete moves to the Trash (a Live Photo's photo and video together). It never adds or
  edits a file. Opening a single file (from Finder, or by dropping it on GalleryLens) opens the
  directory it's in, so the other files in that directory are shown too. The Mac App Store
  version can use a directory only with your permission. You give it by choosing the directory in
  the Open panel, dropping it, or opening it from Finder. GalleryLens saves that permission, for
  later launches, for the ten directories you opened last and the directories inside them. A
  window keeps the permission it opened its directory with for as long as it stays open, even
  after the directory leaves Open Recent. When it can't read a file's directory, it asks you to
  choose that directory first.
- It keeps these on your Mac only:
  - its settings;
  - the ten directories you opened last, with the permission to reopen them;
  - the sort order you chose for each directory, for up to 200 directories, by their paths;
  - a cache of thumbnails.
- Settings → Clear Cache removes the thumbnails. The one exception: if a directory you opened since
  GalleryLens started holds the cache or lies inside it (your home directory or its Library, for
  example),
  GalleryLens leaves the cache alone until it quits, so it never touches a directory you're viewing.
  To clear the cache then, quit GalleryLens, open it again without opening a directory, and use Clear
  Cache. Or, with GalleryLens quit, delete the thumbnails directory alone:
  - from GitHub: `~/Library/Caches/com.mtikhomirov.gallerylens/Thumbnails`;
  - from the Mac App Store:
    `~/Library/Containers/com.mtikhomirov.gallerylens/Data/Library/Caches/com.mtikhomirov.gallerylens/Thumbnails`.
- The settings, recent directories and sort orders stay in GalleryLens's preferences, even if you
  delete the app. To remove them, quit GalleryLens and:
  - for the version from GitHub, run `defaults delete com.mtikhomirov.gallerylens` in Terminal and
    delete `~/Library/Caches/com.mtikhomirov.gallerylens`;
  - for the Mac App Store version, delete `~/Library/Containers/com.mtikhomirov.gallerylens`, which
    holds everything it keeps, thumbnails included.

Questions: open an issue at https://github.com/m-tikhomirov/GalleryLens/issues.
