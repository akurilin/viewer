# Viewer

Build a small native macOS app for someone reviewing thousands of photos
and videos in ordinary folders. They should be able to open a file from
Finder immediately, flip through its neighbors and move rejects to Trash
without importing anything or leaving a browsing history in Viewer.

## User experience

- **Open a folder** from the welcome screen, with ⌘O or by dropping it
  onto the window. Let ⇧⌘G accept absolute paths, paths starting with
  `~` and paths relative to the current folder. Start at home when no
  folder is open. Suggest folders by name as the user types, ignoring
  case. Highlight the first match in natural name order. Use ↑ and ↓ to
  select a match, Tab to complete it and Return to open it.
- **Browse** in one dark window. Center it on first launch and restore
  its last size and position on later launches. Put common places, a link
  to Volumes and immediate subfolders in a collapsible sidebar. Select a
  sidebar folder with one click and open it with a double-click. Show
  `..` first under Subfolders when there is a parent. Provide back,
  forward and parent buttons and a menu of ancestors on the folder name.
  Mouse buttons 4 and 5 go back and forward through folder history.
- **Grid** shows square thumbnails with file sizes and video durations.
  Resize tiles with a slider. Default to natural name order so Photo 2
  precedes Photo 10. Offer sorting by name, modification date, creation
  date, size or type in either direction. Filter to images or videos.
- **Move files to Finder** by dragging one thumbnail or a group selected
  with ⌘-click, ⇧-click or ⌘A. Offer only a move regardless of modifier
  keys. Let Finder move the files and the folder watcher update the grid.
- **Include Subfolders** (⇧⌘S) combines the whole tree in one grid.
  Show relative paths in the viewer so repeated names like
  `Italy/IMG_0001.jpg` and `Spain/IMG_0001.jpg` are easy to distinguish.
  Right-click a nested file and choose Go to Folder to open its
  containing folder with that file selected.
  Keep the choice across folder changes and start each session with it off.
- **Inspect a file** by hovering over its tile for two seconds. Show the
  filename, format, size, dates, relative folder and available video
  duration. Keep the details available even when the preview fails.
- **Preview a video** silently on hover. Loop only the hovered clip and
  stop when the pointer leaves or the grid scrolls. Reveal a timeline
  over the bottom fifth of the tile. Click to jump or drag to scrub,
  then resume on release.
- **Open an item** with a double-click, Return or Space. Show its name
  and position. Step with ← and →. Pinch to zoom a photo or use Z or a
  double-click to toggle between fit and actual size. Animate GIFs.
  Loop videos with sound and use Space to pause or resume. Esc or Return
  brings the current item back into view and selects it in the grid.

## Files and privacy

Read the folder directly. Skip hidden entries and packages such as Photos
libraries. Watch the same scope the grid displays, group bursts of disk
changes and offer ⌘R for manual refresh. Track files by path so changes
elsewhere preserve selection, scroll position and playback.

| Event | Viewer behavior |
| --- | --- |
| Finder opens a file | Show it immediately. Fill in the counter and enable navigation when the sorted folder arrives. |
| Another app replaces the open photo | Keep the old pixels visible while decoding the replacement. |
| Another app removes the open file | Return to the grid. |
| The user ⇧-clicks a thumbnail | Select the entire range across rows, starting at the last clicked thumbnail. |
| The user chooses **Move to Trash** or presses ⌘Delete | Move the grid selection or the open file to the system Trash. Right-clicking within a selection keeps it intact. For single files, advance to the next item or the previous one at the end. Ignore key repeats. |
| The user clicks **Undo** or presses ⌘Z | Restore one group to its original folders without overwriting newer files. Allow repeated undo until quit, even after the notice disappears. |

Keep navigation, thumbnails, playback positions and undo history in memory.
Use an in-app folder picker to avoid saving the last directory. Keep no
catalog, recent-items list or analytics. The only folder path to save is
one the user chooses with **Set Starter Folder**. Let them change or remove
it. A file or folder supplied at launch takes priority. If the starter
folder is unavailable, show the welcome screen and retain the choice.

## Architecture and performance

Use Swift and AppKit on macOS 14 or newer. Use ImageIO for stills and
AVFoundation and AVKit for video thumbnails, previews and playback. Rely
on native codecs. Show a missing preview or a clear playback error when
macOS cannot decode a file.

Scan metadata and sort off the main thread. Calculate visible rows
directly in an NSCollectionView. Limit concurrent decodes and cancel work
as tiles leave the screen. Fill empty tiles with usable embedded previews
before sharpening them. On resize, keep the cached thumbnail until the
final size is ready. Target 192 MiB for the thumbnail cache.

Decode the open photo separately from the grid. Prepare pixels for display
in the background, preserving orientation and color. Open large JPEGs at
window resolution and fetch full detail on zoom. Once the photo is visible,
prepare one neighbor in the direction of travel. Target 1/32 of physical
memory for decoded photos, capped at 768 MiB. Allow a larger single image
to open and release the photo cache on return to the grid.

## Acceptance checks

Run `./scripts/check.sh` without showing test windows. Build, sign and
verify the release at `Viewer.app` in the project root.

1. Open a folder, scroll to its last row and add a photo in Finder. The
   new item appears without a manual refresh.
2. Open the first photo directly, step right and press Esc. The grid
   selects the second photo.
3. Hover over a video, then open it. The preview plays silently and Space
   pauses full-size playback.
4. Shift-click across rows and trash the selection from its context
   menu. Trash the remaining files with ⌘Delete. Undo each group.
5. Include subfolders, add a nested photo and switch back. The grid picks
   up the addition and then shows only the top level.
6. Set a starter folder and relaunch. Viewer opens that folder. Remove
   the setting and confirm the next ordinary launch shows the welcome screen.
