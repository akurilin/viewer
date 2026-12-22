# Viewer

A small native macOS media browser. Open a folder or drop one onto the window. In the sidebar, click a place or subfolder once to select it and double-click to open it. Viewer reads one level at a time unless you include subfolders, so opening a parent folder does not start scanning an entire drive.

## Start Viewer

In Finder, double-click **Viewer.app** in this folder. The older location at `build/Viewer.app` points to this same app. If a new build was installed while Viewer was running, reopening it switches to the new build and starts a new session.

Viewer opens centered the first time. After you move or resize the window, Viewer remembers its size and position for the next launch.

On a fresh checkout or after editing the code yourself, double-click **Start Viewer.command**. It opens Terminal, builds the app if needed, and launches Viewer. Building requires macOS 14 or newer and Xcode.

Press **⇧⌘G** to go directly to a folder. Type part of a path like `~/Pic` to see matching folders in name order. Use **↑** or **↓** to change the highlighted match, **Tab** to complete it and see its subfolders, or **Return** to open it. After a trailing slash, Return opens the folder you typed. Relative paths start from the current folder, or your home folder on the welcome screen.

To build and run from Terminal, use the following commands.

```sh
./scripts/build.sh
open Viewer.app
```

Run `./scripts/check.sh` to run tests and update the locally signed release without opening any windows. The build checks the signature and matches the executable's build ID to the Swift release. You can also open `Package.swift` in Xcode or use `swift run Viewer /path/to/folder`.

## Browse

Hover over a grid item for two seconds to see its full filename, format, size, creation and modification dates, and video duration when available. The card also shows the relative folder when browsing subfolders. File details work even when Viewer can't load a preview.

Videos loop automatically in the full-size viewer and in silent hover previews. Move the pointer off a thumbnail to stop its preview.

To see everything below a folder in one grid, click the stack button in the toolbar or press **⇧⌘S**. Do it again to go back to just that folder. The setting stays on as you move between folders and is off at each launch. Hidden folders and packages, such as a Photos library, are skipped. Right-click a nested file and choose **Go to Folder** to open its containing folder in Viewer with that file selected. Use Back to return.

To open the same folder every time, browse to it and click **Set Starter Folder** at the bottom left of the sidebar. The same link takes you back to that folder, switches to a different one, or removes it. Opening a file or folder from Finder still goes straight there.

Viewer watches the open folder for additions, removals, and renames. Updates keep your sort, filter, scroll position, and selection. An open photo or video stays open when other files change. If another app removes the open file, Viewer returns to the grid. Use ⌘R for a manual refresh on volumes that don't deliver change notifications.

Right-click any selected thumbnail to move the whole selection to Trash. Right-clicking outside the selection targets only the clicked file. Moving a single file to Trash advances to the next item, or the previous one at the end. Click **Undo** in the popup or press **⌘Z** to restore the entire group to its original folders. You can press ⌘Z repeatedly, even after the popup disappears. Undo history stays in memory until Viewer quits. After that, use Finder to recover files still in Trash.

| Action | Control |
| --- | --- |
| Open a folder | ⌘O or drag a folder onto the window |
| Go to Folder | ⇧⌘G, then type or paste a path and press Return |
| Back or forward through folder history | Mouse buttons 4 and 5, or ⌘[ and ⌘] |
| Parent folder | Double-click `..` at the top of Subfolders or press ⌘↑. Click the folder name to jump to any ancestor. |
| Toggle sidebar | ⌘S |
| Refresh folder | ⌘R |
| Resize thumbnails | Toolbar slider |
| Include or leave out subfolders | ⇧⌘S or the stack button at the upper right |
| Sort and filter | Two menus at the upper right |
| Select multiple files | Click the first file and ⇧-click the last to select a range across rows. ⌘-click to toggle individual files, or ⌘A to select all. |
| Move files to a Finder folder | Drag any selected thumbnail into the folder. Viewer only offers a move, even with modifier keys held. For videos, drag above the timeline. |
| Preview a video silently | Hover over its thumbnail |
| Jump or scrub in a preview | Hover over the bottom 20% to reveal the timeline. Click to jump or drag to scrub. Release to resume. |
| Open an item | Double-click, Return or Space |
| Move the selection or open item to Trash | ⌘Delete (Backspace), or right-click a selected thumbnail and choose Move to Trash |
| Undo Move to Trash | ⌘Z or click Undo in the popup |
| Previous or next item | ← or → |
| Zoom a photo | Pinch, double-click or Z |
| Play or pause | Space |
| Return to the grid | Esc or Return |
| Full screen | ⌃⌘F |

## Formats

ImageIO handles JPEG, HEIC, PNG, TIFF, WebP, AVIF and many camera RAW formats, depending on the installed macOS version. The detail view also plays animated GIFs. AVFoundation and AVKit handle supported video codecs, including H.264 and HEVC in MP4 and MOV.

Video thumbnails, hover previews and playback use the codecs available in macOS. Unsupported or damaged videos may appear in the grid without a preview and fail to play.

## Privacy and performance

Viewer keeps navigation and thumbnails in memory. The only location it saves is a starter folder, and only if you set one. It has no catalog, recent-items list, analytics or saved playback positions. The folder picker avoids the last-directory bookmark written by the system open panel. Viewer does not control Finder, operating system logs, cloud file providers or other apps.

The collection view calculates visible rows directly. Background workers downsample images, limit concurrent video decoding and discard requests for recycled cells. When a photo or RAW file contains its own preview, the grid shows that first and sharpens it if needed. The thumbnail cache has a 192 MiB cost target.

Full-size photos decode separately from the grid. While you look at one, Viewer prepares the next in the direction you are moving, so the arrow keys respond immediately. Large JPEGs open at the size of the window and load their remaining pixels when you zoom. Decoded photos stay in memory only while the viewer is open. Viewer aims to keep them within 1/32 of the Mac's memory, up to 768 MB, though a single larger photo still opens. A file opened from Finder appears before its folder finishes loading.
