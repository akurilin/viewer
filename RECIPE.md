# Viewer

Viewer is a native macOS app for reviewing thousands of photos and videos
in ordinary folders. A photographer can compare shots from a burst, check
focus and exposure, drag keepers into a Finder folder and send rejects to
the Mac’s Trash. Viewer works directly on the originals. There’s no import
step, catalog or editor.

## A photo can open before its folder

When a user opens `Trip/Photo 2.jpg` from Finder, Viewer can display
the photo right away. It needs the rest of `Trip` only to answer questions
like “Which photo comes next?” The photo decoder and the folder scan
start independently. The grid can still be empty when the photo appears.

Once the sorted folder arrives, Viewer matches the open file by path.
The counter and arrow controls become available, along with file operations.
In a folder containing just `Photo 2.jpg` and `Photo 10.jpg`, the counter
reads **1 / 2**. The right arrow advances to Photo 10. Esc returns to the
grid with Photo 10 selected. Even if the user presses Esc before the scan
finishes, the grid reveals the requested photo when it’s ready.

## The window and its folders

Viewer has one dark, resizable AppKit window. It opens centered the first
time, remembers its frame and supports full screen (⌃⌘F). Closing the
window quits Viewer. The welcome screen pairs a stack of sunset
mountain photos with a drop hint and a blue **Open Folder…** button.
The app icon shares the landscape. A compact toolbar and a lighter left
sidebar frame the grid during browsing.

| Feature | Behavior |
| --- | --- |
| Opening media | Viewer accepts a folder, image or video from Finder, a drop on the window or a path argument. Opening a file clears the media filter. ⌘O opens the folder picker. |
| Go to Folder (⇧⌘G) | Paths can be absolute, `file://` URLs, home-relative with `~`, or relative to the current folder (home on the welcome screen). Suggestions match a prefix regardless of case. An exact match takes priority over the first result in natural order. ↑/↓ change the selection, Tab completes a component and Return opens the selection. A trailing slash with no selection opens the typed folder. |
| Sidebar (⌘S) | Places include Home, Desktop, Downloads, Pictures, Movies, Dropbox when available and Volumes. Subfolders lists `..` when there’s a parent, then immediate children. A single click selects a row. A double-click opens it. |
| Folder history | Toolbar buttons, `⌘[` and `⌘]`, and mouse buttons 4 and 5 navigate back and forward. The up button and ⌘↑ open the parent. The folder name opens an ancestor menu. A failed open leaves the grid and history intact and explains the problem. |

### What survives a relaunch

The sidebar’s **Set Starter Folder** link lets the user set, revisit,
replace or remove a default folder. A Finder request takes precedence
over a path argument, which takes precedence over the starter folder.
An unavailable starter leaves the welcome screen visible with an explanation.
The choice survives a disconnected drive.

The starter folder is the only location Viewer saves. Browsing elsewhere
never changes it. A custom folder picker avoids the system open panel’s
last-directory bookmark. History, selection, grid options, thumbnails,
playback positions and undo live only in memory. Viewer has no session
restoration, recent-items list or analytics.

Existing installations use bundle ID `local.alex.Viewer`, AppKit frame
name `Viewer` and two standard user defaults, `starterFolder` for the
optional path and `showPhotoInfo` for the photo overlay.

## The grid

The grid initially shows all media directly inside the current folder.
Opening a drive therefore costs one directory listing. **Include Subfolders**
(⇧⌘S or the stack button) combines the tree into one grid while the sidebar
still lists immediate children. This choice follows the user between
folders and resets at launch. Scans skip hidden entries, packages such
as Photos libraries and unreadable subtrees. Recursion ignores directory
links.

The toolbar shows an item count, a thumbnail size slider, filters for all
media, images or videos, and a sort menu. Natural name order is the default.
Name and extension start ascending. Creation date, modification date and
size start descending. All five orders are reversible. Ties fall back to
natural name and then full path. An empty folder and an empty filter result
have different explanations.

Tiles are closely spaced square crops with rounded corners, an accent
outline for selection, compact decimal file sizes and video duration badges.
Resizing keeps the first visible tile in view. A two-second hover reveals
the filename, format, size, dates, relative folder and available duration
even if the preview failed.

Relative paths distinguish shots like `Italy/IMG_0001.jpg` and
`Spain/IMG_0001.jpg` in detail. A nested tile’s **Go to Folder** action
opens its containing folder with that shot selected. Back returns to the
combined view.

## Photos and video

A double-click, Return or Space opens an item in a detail view that fills
the window. The header shows its name and position. ← and → follow the
filtered grid order without wrapping. Esc or Return stops playback and
reveals the current item in the grid.

**Photos** initially fit the window. Pinch zoom is continuous. Z or a
double-click toggles between fit and actual size, with a 2× enlargement
for photos that already fit at full resolution. Animated GIFs play in
detail.

**Photo info** (I or ⓘ) is a click-through overlay fixed at the upper
left while the photo zooms underneath. It starts off. Its visibility
preference persists across photos and launches, but the overlay is absent
from the grid and videos. Focal length, aperture, shutter speed and ISO
lead, followed by available camera, lens, exposure, location, GPS, pixel
dimensions, format, size, color, artist and software details. Capture time
reflects the camera’s clock. A fallback file creation date is labeled
**Created**. Viewer clears old values when the photo changes and reads
metadata locally in the background only while enabled. Coordinates stay
on the Mac.

**Videos** loop silently on hover, one tile at a time. The bottom fifth
of the tile reveals a timeline. A click seeks, a drag scrubs and playback
resumes on release. Moving off the tile, scrolling or opening detail stops
the preview. In detail, a video loops with sound and Space pauses or resumes
playback.

## Selection, moves and recovery

⌘-click toggles individual tiles and ⌘A selects all. ⇧-click extends an
inclusive range across rows in either direction, keeping the same anchor
on repeated clicks. A context click inside a selection acts on the group.
A context click outside it targets just that tile.

Dragging a selection to Finder offers only a move, regardless of modifiers.
For video, the drag starts above the timeline. Finder moves the original
files and the folder watcher updates the grid. Dropping back onto Viewer
has no effect.

**Move to Trash** (⌘Delete) acts on the grid selection or just the open
file in detail. Only regular files qualify. Sidebar focus protects an old
grid selection, and holding the key never deletes a succession of shots.
A single removal advances in the same view, falling back to the previous
item at the end or the empty grid after the last removal. Failed items
in a batch remain selected with an explanation.

Each batch records the original paths and actual Trash destinations
because macOS can rename files in Trash. The Undo notice is brief, but
⌘Z restores one batch at a time across folder changes until quit. If a new
file occupies an original path, Viewer restores the rest, explains the
conflict and retains the unresolved entries for the next ⌘Z. The newer
file stays untouched.

## How browsing stays responsive

Viewer uses Swift and AppKit on macOS 14 or newer. It recognizes media by
extension so a scan doesn’t decode every file. ImageIO handles JPEG, HEIC,
PNG, TIFF, WebP, AVIF and camera RAW. AVFoundation and AVKit handle video,
including MOV and MP4. Support depends on native codecs. Recognized files
that fail to decode still have a tile, a warning and a clear error in detail.

### File identity across live updates

The browser owns the current folder and the sorted, filtered view of its
contents. Scanning and sorting happen off the main thread. Only the latest
request can replace the view. Monitoring starts before the scan so changes
during a long listing are captured. A directory watcher covers one level.
FSEvents covers a whole tree. Bursts of changes share a rescan, and ⌘R
provides a manual refresh on volumes with unreliable notifications.

A path identifies a file across snapshots. For example, when Photo 1
arrives ahead of selected photos 2 and 3, a drag still moves 2 and 3.
Unrelated changes preserve scroll position and playback. Size and
modification time distinguish an edit at the same path. The old photo
stays visible while its replacement decodes. A missing path returns the
user to the grid.

### Two different kinds of image work

The grid favors filling every visible tile quickly. Its `NSCollectionView`
layout calculates visible rows directly. Bounded workers fill empty tiles
with usable embedded previews before sharpening them. Offscreen requests
are cancelled and late results cannot paint a recycled cell. The thumbnail
cache targets 192 MiB and supplies temporary pixels during resizing.

Detail favors the current photo. A cached thumbnail can appear immediately.
Large JPEGs decode at window resolution first and gain detail on zoom or
enlargement. Background preparation accounts for orientation and color.
Even a decoded photo can stall the window if Core Animation has to copy
its pixels on the main thread. Viewer prepares large images in IOSurface
memory that the GPU can already access.

Once the current photo is visible, Viewer prepares one neighbor in the
direction of travel. A reversal never waits behind an unrelated preload.
The decoded photo cache targets 1/32 of physical memory up to 768 MiB.
A single larger photo can still open. Returning to the grid releases
the cache.

## Distribution and performance evidence

The Swift package builds with Xcode. `Start Viewer.command` builds when
needed and opens the app. `swift run Viewer /path/to/folder` accepts a
starting directory. The release is an ad hoc signed `Viewer.app` at the
repository root, also reachable via `build/Viewer.app`. Finder recognizes
it as an alternate viewer for folders, images and movies. A deliberate
reopen after a rebuild switches versions without interrupting an active
session during installation.

The release check exercises the real browser in hidden windows with
temporary media and isolated preferences, then verifies the signature and
release binary UUID. The README illustrates the grid, photo info and
bidirectional video scrubbing with offscreen captures of credited media.

A separate benchmark compares the working release with a pinned revision
on the same reproducible album of 2,000 JPEG, HEIC and PNG files. Six
pairs of fresh processes alternate which build goes first after warm-up.
The suite covers the first 15 tiles, unseen rows, scroll stalls and gaps,
direct and grid opens, full-resolution zoom, stepping both ways through
a burst and peak memory.

A thumbnail counts as a populated grid tile. A photo open counts only
when decoded photo pixels reach the display layer. Timings reflect warm
file caches and exclude screen refresh. The README reports arithmetic
means, including each arrow press. A regression requires an increase above both 30%
and a minimum absolute threshold specific to the metric. Both thresholds
apply to the median and to at least two thirds of the measured pairs.
This filters out isolated spikes and tiny changes to fast operations.
