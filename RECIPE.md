# Viewer

Build a native macOS app for reviewing thousands of photos and videos
in ordinary folders. Read files directly. There is no import, catalog
or editing workflow.

## A review session

Open `Trip/Photo 2.jpg` from Finder. The photo appears while Viewer lists
the folder. When the counter appears, press → for `Photo 10.jpg`, Z to
check focus and Esc to find that shot selected in the grid.

Turn on **Include Subfolders**. Two cameras both produced `IMG_0001.jpg`.
Hover to see which folder each came from. Drag keepers to Finder, select
a range of rejects and press ⌘Delete. One ⌘Z puts the whole group back
in its original folders.

## Window and navigation

Use one dark, resizable AppKit window. Center it on first launch, remember
its frame, support full screen (⌃⌘F) and quit when it closes. Center a
stack of sunset mountain photos, a drop hint and a blue **Open Folder…**
button on the welcome screen. Use the same landscape for the app icon.
When browsing, frame the grid with a lighter left sidebar and top toolbar.

| Action | Behavior |
| --- | --- |
| Open | Accept a folder, image or video from Finder, a drop or the first path argument. Opening a file clears the media filter. ⌘O opens an in-app folder picker to avoid the system panel’s last-directory bookmark. |
| Go to Folder (⇧⌘G) | Accept absolute paths, `file://` URLs, `~` and paths relative to the current folder or home. Suggest folders by case-insensitive prefix in natural order. Highlight an exact match or the first result. ↑/↓ select, Tab completes with a slash and Return opens the selection. With a trailing slash and no selection, open the typed folder. |
| Sidebar (⌘S) | List Home, Desktop, Downloads, Pictures, Movies, Dropbox if present and Volumes. Under Subfolders show `..` when a parent exists, then immediate children. Click to select, double-click to open. |
| Navigate | Back and Forward use toolbar buttons, `⌘[` and `⌘]`, or mouse buttons 4 and 5. Go up with the parent button or ⌘↑. Click the folder name for ancestors. Explain a failed open and preserve the previous grid and history. |
| Set Starter Folder | Use the bottom-left link to set, revisit, replace or remove a default folder. Launch priority is Finder, path argument, starter folder, then welcome screen. If the starter is missing, explain why on the welcome screen and retain the choice. |

Keep the bundle ID `local.alex.Viewer` and the AppKit frame name `Viewer`.
Store the optional `starterFolder` path and `showPhotoInfo` toggle in
standard user defaults so preferences survive a rebuild. Browsing never
updates the starter folder. Keep history, selection, grid options,
thumbnails, playback positions and undo in memory only. Disable session
restoration. Keep no recent-items list or analytics.

## Grid and detail

**Scope and order.** Start with all media in the current folder only.
The stack button or ⇧⌘S combines the entire tree into one grid until
toggled off, including across folder changes. The sidebar stays shallow.
Skip hidden entries, packages such as Photos libraries, and unreadable
subtrees. Never follow directory links during recursion. Show relative
paths in detail. A nested tile’s **Go to Folder** opens its containing
folder with that file selected. Back returns to the combined view.

Show the item count, a tile-size slider and filter and sort menus. Offer
All Media, Images and Videos. Default to natural name order. Name and file
extension start ascending. Creation date, modification date and size start
descending. Allow either direction. Break ties by natural name then full
path so repeated names have a stable order. Distinguish an empty folder
from a filter hiding everything.

**Inspect.** Use closely spaced square crops with rounded corners, an
accent outline on selection, compact decimal file sizes and video duration
badges. Keep the first visible tile in view while resizing. After two
seconds of hover, show the full filename, format, size, dates, relative
folder and available duration, even if the thumbnail failed.

Only the hovered video loops silently. Stop on exit, scroll or opening
detail. In the bottom fifth of the tile, reveal a timeline. Click to seek
or drag to scrub, resuming on release. Drag above it to move the file.

**Open.** Double-click a tile or press Return or Space on a selection.
Detail fills the window with the filename, position and navigation controls.
←/→ follow the filtered grid order without wrapping. Fit photos initially.
Pinch to zoom. Z or double-click toggles fit and actual size (2× if the
photo already fits at full resolution).

**Photo info.** Press I or click ⓘ to toggle a small, click-through overlay
in the upper left of the single-photo view. Start with it off. Remember
the choice across photos and launches. Keep it fixed while zooming and
hide it in the grid and during video playback.

Read embedded metadata locally, off the main thread, only when enabled.
Clear stale values when stepping or reloading. Lead with focal length,
aperture, shutter speed and ISO. Include available camera, lens, exposure,
place names, GPS, dimensions, format, size, color, artist and software
details. Preserve the camera's capture time. If missing, label the file
creation date **Created**. Leave the filename in the header.

Animate GIFs. Loop videos with sound and use Space to pause or resume.
Esc or Return stops playback and reveals the current item selected in the
grid, even if the user left detail before the initial scan finished.

## Moving and recovering files

- ⌘-click toggles items, ⌘A selects all and ⇧-click selects an inclusive
  range across rows in either direction. Repeated ⇧-clicks keep the anchor.
  Right-click inside a group to act on it or outside to target just that tile.
- Drag one or more original file URLs to Finder. Offer only a move even
  with modifiers held. Finder performs it and Viewer observes the change.
  Dropping the selection back on Viewer does nothing.
- **Move to Trash** or ⌘Delete targets the grid selection or just the open
  item in detail. Ignore key repeats. Sidebar focus must never trash a stale
  grid selection. When opening a file from Finder, wait for its position
  in the folder before enabling changes. Only move regular files to the
  system Trash.
- After a single removal, stay in the same view and advance to the next
  item, falling back to the previous one or the empty grid. For a batch,
  report failures and leave failed items selected. Record each successful
  move’s original path and actual destination because macOS may rename it.
- Show a brief **Undo** notice. ⌘Z restores one batch at a time, newest
  first, across folder changes until quit. Never overwrite a new occupant
  of an original path. Restore what can be restored, explain the conflict
  and keep the remaining items together for another ⌘Z.

## How it stays responsive

Use Swift and AppKit on macOS 14 or newer. Rely on ImageIO for stills
including JPEG, HEIC, PNG, TIFF, WebP, AVIF and camera RAW, and on
AVFoundation and AVKit for video including MOV and MP4. Recognize files
by extension without decoding every item. Native codec support varies.
Keep a recognized but damaged file in the grid with a warning and show a
clear error if it cannot open.

**The browser owns the session.** A background scan supplies a snapshot
of directories and file metadata. Filter and sort off the main thread.
Only the latest request may update the window. On a Finder open, start
detail from the file alone. Attach its position and enable stepping when
the sorted snapshot arrives. Never wait for grid thumbnails.

**Live updates.** Start monitoring before scanning. Watch directory entries
in shallow mode and the tree with FSEvents in recursive mode.
Combine bursts into bounded rescans so a large copy leaves the app usable.
⌘R reloads manually. Match by path across live updates, preserving selection,
scroll offset and ongoing playback when other files change. Check size and
modification time to invalidate stale pixels. Keep the old photo visible
until its replacement decodes or fails. If the path disappears, return to
the grid.

**Separate grid and detail work.** Calculate visible rows directly in an
`NSCollectionView`. Limit concurrent decodes, cancel offscreen requests
and never paint a recycled tile with an old result. Fill empty tiles with
usable embedded previews before sharpening them. Keep cached pixels while
resizing. Target 192 MiB for thumbnails.

Prepare display-ready photo pixels in the background, preserving orientation
and color. Use a cached thumbnail while waiting. Decode large JPEGs for the
window first, then load more detail on enlargement or zoom. Once the photo
is visible, prepare one neighbor in the direction of travel. A change of
direction must not wait behind unrelated preloading. Target 1/32 of physical
memory for decoded photos, capped at 768 MiB. Allow a single larger image
to open. Release this cache on return to the grid.

## Open choices

Choose the internal types, concurrency primitives, cache eviction policy,
layout measurements and exact artwork. For example, the grid and detail
can share a scheduler if thumbnail work never blocks the open photo.

## Show the browsing experience

Lead the README with the problems Viewer solves and a grid screenshot.
Show a full-size photo with the **I** overlay displaying the shot’s
published camera settings. Include a looping demo of the pointer scrubbing
both ways across a video's timeline with neighboring thumbnails visible.
Explain how to hover, drag and release without opening the clip.

Use `./scripts/screenshots.sh` to capture the real views offscreen with
credited demo media. Keep source downloads out of Git and include the
generated images and animation in the repository. See the
[capture instructions](docs/guide.md#recreate-the-screenshots).

## Measure browsing performance

Run `./scripts/benchmark.py` separately from the functional checks on an
idle Mac. Compare the working release build with a pinned revision using
one shared temporary album of 2,000 reproducibly generated JPEG, HEIC
and PNG files. Warm up both builds, then alternate their order across
six measured pairs in fresh processes.

Measure the first 15 thumbnails, a jump to unseen rows, scrolling stalls
and missing thumbnails, direct and grid photo opens, full-resolution zoom,
stepping through a burst in both directions and peak memory. Wait for
decoded photos beyond the thumbnail placeholder. Keep video scrubbing
in the feature demo and out of the timing suite.

Save raw passes and averages to `build/benchmarks.json`. Apply the
[regression rules](docs/benchmarks.md#how-a-regression-is-decided) to
medians and paired results. On success, write reusable Markdown to
`build/benchmarks.md`. Only `--update-readme` refreshes the marked README
section. Publish arithmetic means for the working build, counting each
arrow press, plus scrolling totals, hardware, macOS and run count.
Explain that timings use a warm file cache and stop at layer updates
before display refresh.

## Delivery and acceptance

Provide a Swift package buildable with Xcode. Support `swift run Viewer /path/to/folder`
and a double-clickable `Start Viewer.command` that builds when needed and
opens the app. Have `./scripts/build.sh` install an ad hoc signed release at
`Viewer.app` in the root, keep `build/Viewer.app` pointing to it and verify
the signature and release binary UUID. Register as an alternate Finder
viewer for folders, images and movies. If rebuilt while running, switch to
the new build on deliberate reopen, leaving the current session alone until then.

Have `./scripts/check.sh` run windowless end-to-end checks before building.
Exercise the real browser using temporary folders, generated images and a
short local movie, with isolated preferences. No personal library is needed.

1. **Open without waiting.** Open Photo 2 directly in a folder with
   Photo 2 and Photo 10. Detail appears before the grid fills. Once it
   reads `1 / 2`, press → then Esc. Photo 10 is selected.
2. **Keep identity across updates.** Scroll to the last row of photos
   2 through 100. Select 99 and 100. Add photo 1 externally. The count
   reaches 100 without a manual refresh. Drag the selection to a sibling
   folder. Only 99 and 100 move, even though both changed position.
3. **Follow the tree.** Start with one top-level photo and one each in
   Italy and Spain. Toggle recursion on and add a photo under Italy.
   Expect four tiles. Go to Folder on the new tile, verify its selection,
   go Back and toggle recursion off. Only the top-level photo remains.
4. **Preview and play.** Hover a movie, scrub and release. It continues
   silently. Open it, pause with Space and return to the grid.
5. **Undo groups.** In an eight-photo grid, click tile seven, then
   ⇧-click tile two across rows. Trash the six via their context menu,
   then ⌘A and ⌘Delete. Two successive undos restore two, then all eight.
6. **Remember only the chosen folder.** Set A as starter, browse B and
   quit. An ordinary launch opens A. Launching with B opens B. Remove the
   starter setting and relaunch normally to see the welcome screen.
7. **Compare photo details.** Open a photo, press I and step to a photo
   with different dimensions. The overlay updates. Esc hides it in the
   grid. Relaunch and open a photo to see it again. Press I to hide it.
