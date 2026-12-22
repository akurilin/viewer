# Viewer guide

## Browse

Drop a folder onto Viewer or press **⌘O**. In the sidebar, click a folder once to select it and double-click to open it. Viewer remembers the window size and position between launches.

Press **⇧⌘G** to go directly to a folder. Type part of a path like `~/Pic` to see matching folders in name order. Use **↑** or **↓** to change the highlighted match, **Tab** to complete it and see its subfolders, or **Return** to open it. After a trailing slash, Return opens the folder you typed. Relative paths start from the current folder, or your home folder on the welcome screen.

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

## Privacy

Viewer keeps navigation and thumbnails in memory. The only location it saves is a starter folder, and only if you set one. It has no catalog, recent-items list, analytics or saved playback positions. The folder picker avoids the last-directory bookmark written by the system open panel. Viewer does not control Finder, operating system logs, cloud file providers or other apps.

## Build and check Viewer

Double-click **Start Viewer.command** to build and open Viewer. It rebuilds when the source changes. After that you can open **Viewer.app** directly in Finder. If Viewer is already running, reopening it after a rebuild starts a new session.

Run `./scripts/check.sh` to test, build, sign and verify the app without opening windows. The app lives in the project root. The older path `build/Viewer.app` points to the same app. To open a particular folder from Terminal, run `swift run Viewer /path/to/folder`.

## Recreate the screenshots

On a Mac with Xcode, run `./scripts/screenshots.sh` from the project root. It downloads the [15 credited Unsplash photos](../scripts/demo-photos.tsv) into `build/screenshots/` on the first run and reuses them on subsequent runs. The temporary Iceland album uses only those photos.

The script renders Viewer's grid and photo view in a hidden window and writes both JPEGs to [docs/screenshots](screenshots/). It needs no screen recording access. The window controls, sidebar shortcuts and display scale can vary by Mac.
