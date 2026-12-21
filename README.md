# Viewer

A small native macOS media browser. Open a folder or drop one onto the window. Viewer reads one level at a time, so opening a parent folder does not start scanning an entire drive.

## Run

On macOS 14 or newer with Xcode installed, run the following commands from the repository.

```sh
./scripts/build.sh
open build/Viewer.app
```

The script produces a locally signed release build. You can also open `Package.swift` in Xcode or use `swift run Viewer /path/to/folder`. Run the tests with `swift test`.

## Browse

| Action | Control |
| --- | --- |
| Open a folder | ⌘O or drag a folder onto the window |
| Jump to a path | Paste into the folder picker's path field and press Return |
| Back or forward | ⌘[ or ⌘] |
| Parent folder | ⌘↑ or click the folder name to jump to any ancestor |
| Toggle sidebar | ⌘S |
| Refresh folder | ⌘R |
| Resize thumbnails | Toolbar slider |
| Sort and filter | Two menus at the upper right |
| Open an item | Double-click, Return or Space |
| Previous or next item | ← or → |
| Zoom a photo | Pinch, double-click or Z |
| Play or pause | Space |
| Return to the grid | Esc or Return |
| Full screen | ⌃⌘F |

## Formats

ImageIO handles JPEG, HEIC, PNG, TIFF, WebP, AVIF and many camera RAW formats, depending on the installed macOS version. The detail view also plays animated GIFs. AVFoundation and AVKit handle supported video codecs, including H.264 and HEVC in MP4 and MOV.

Viewer can use two optional tools already present on a Mac when native decoding fails. It loads the matching-architecture VLC 3 library inside `/Applications/VLC.app` for additional video playback, including MKV. For additional video thumbnails it looks for FFmpeg with the `fd` input protocol in `/opt/homebrew/bin` or `/usr/local/bin`. Neither is bundled. Unsupported or damaged files may have no preview or may fail to play.

## Privacy and performance

Viewer keeps navigation and thumbnails in memory. It has no catalog, recent-items list, analytics or saved playback positions. The folder picker avoids the last-directory bookmark written by the system open panel. Viewer does not control Finder, operating system logs, cloud file providers or other apps.

The collection view calculates visible rows directly. Background workers downsample images, limit concurrent video decoding and discard requests for recycled cells. The thumbnail cache has a 192 MiB cost target. Full-size photos decode separately, one at a time.
