# FolderFlow

FolderFlow is a native macOS monitor for Google Drive ZIP downloads. It waits
until split archives are stable, then extracts and merges them into one chosen
destination while preserving the folders and subfolders stored in each ZIP.

The first screen is the working monitor: a ZIP inbox, extraction destination,
archive queue, and recent extraction history, presented with native macOS
vibrancy and glass materials.

## Features

- Recognizes Google Drive names such as
  `Folder-20260707T190351Z-3-001.zip`
- Optionally processes every ZIP in the selected inbox
- Requires two stable size/date observations before extraction
- Automatically scans about every three seconds while monitoring is enabled
- Reconstructs and merges the ZIPs' original nested folder hierarchy
- Optionally removes underscores from every extracted file and folder name
- Never overwrites existing files; collisions become `name 2.ext`, `name 3.ext`
- Rejects unsafe absolute, traversal, control-character, and backslash paths
- Extracts into isolated staging and skips symbolic links
- Keeps source ZIP archives in place
- Remembers folders, options, processed archives, and monitoring state

## Requirements

- macOS 13 Ventura or newer
- Xcode 16 or newer, or another compatible Swift 6 toolchain
- `/usr/bin/zipinfo` and `/usr/bin/ditto`, included with macOS

## Run

```bash
git clone https://github.com/Jashanveer/FolderFlow.git
cd FolderFlow
swift run FolderFlow
```

You can also open `Package.swift` in Xcode and run the `FolderFlow` executable.

To create a standalone app bundle locally:

```bash
./scripts/build-app.sh
open .build/FolderFlow.app
```

## Workflow

1. Choose the folder where Google Drive ZIP downloads arrive.
2. Choose one extraction destination.
3. Leave `Google Drive only` selected, or opt into all ZIP files.
4. Turn on monitoring.

FolderFlow keeps every archive, so the original download remains available for
recovery. A processed fingerprint prevents an archive with the same path, size,
and modification date from being extracted again after relaunch. Changes to
those values make it new work.

Cloud downloads must be fully local. FolderFlow stages each archive, validates
the extracted tree, creates only new files, and rolls back files it created if
an extraction fails. Existing destination files are never replaced.

## Test

```bash
swift test
```

Tests build real ZIP fixtures and cover Drive filtering, readiness, traversal
validation, split-archive hierarchy merging, underscore removal, collisions,
symlink exclusion, source archive retention, and rollback.

## License

MIT
