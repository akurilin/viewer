# Viewer

**A fast, native photo and video viewer for macOS.** Drag a folder from Finder onto Viewer to browse thousands of shots without importing them. Open a single photo and it appears while Viewer finds the rest of the folder.

![Viewer showing 15 photos from an Iceland road trip in a single grid](docs/screenshots/grid.jpg)

## Find the shot you remember

**One trip, five folders.** Press **⇧⌘S** to see photos and videos from every subfolder in one grid. When you find the shot, right-click it and choose **Go to Folder** to see what else you took there.

**Find a moment without opening the video.** Hover over a clip to play it silently. Drag left or right along the bottom of the thumbnail to scrub. Let go to keep watching from there.

![A pointer scrubs forward and backward through a puffin video between two Iceland photos in the grid](docs/screenshots/scrub.gif)

<sub><a href="https://commons.wikimedia.org/wiki/File:Atlantic_puffins_(Fratercula_arctica)_in_Iceland.webm">Atlantic puffins in Iceland</a> by buffy goodman, via The Nature Box (<a href="https://creativecommons.org/licenses/by/3.0/">CC BY 3.0</a>). Excerpt cropped and sampled for the demo.</sub>

**Which frame is sharpest?** Use **←** and **→** to flip through a burst. Viewer gets the next shot ready while you look at this one. Press **Z** to check focus and **I** to compare the camera settings behind each shot. **Esc** takes you back to the same shot in the grid.

![Viewer showing Vestrahorn at dusk with the photo info overlay listing exposure, camera, lens and location](docs/screenshots/photo-info.jpg)

## Keep the good ones

Shift-click a range or Command-click individual files. Drag your picks into a Finder folder to **move the originals**. Viewer picks up changes in Finder, so you can keep browsing as files arrive or move.

Select the rejects and press **⌘Delete** to send them to the Mac’s Trash. **⌘Z** restores the whole group to its original folders. Undo is available until you quit Viewer.

## How fast is it?

<!-- benchmarks:start -->
**2,000 photos** on an Apple M2 Max with 64 GB of memory, running macOS 27.3.1.

| Action | Average time |
| --- | ---: |
| Open the folder and fill the first 15 thumbnails | 160.6 ms |
| Jump halfway down and fill 15 new thumbnails | 91.3 ms |
| Open a 12 MP photo directly while its folder loads | 28.6 ms |
| Open a 12 MP photo from the grid | 20.2 ms |
| Zoom to original resolution | 37.1 ms |
| Advance one photo in a burst of 12 and 24 MP shots | 18.1 ms |
| Return to the previous photo in the same burst | 0.7 ms |

**0 of 720** scroll steps took longer than 50 ms. All 15 thumbnails were ready after **180 of 180** rows scrolled into view.

These are averages across 6 runs with a warm file cache. Timing ends when Viewer updates the image layers, before the screen refreshes. [How we measure](https://github.com/akurilin/viewer/blob/main/docs/benchmarks.md)
<!-- benchmarks:end -->

## Get started

You’ll need **macOS 14 or later** and **Xcode**. [Download the source](https://github.com/akurilin/viewer/archive/refs/heads/main.zip), unzip it, and double-click **Start Viewer.command**. It builds the app and opens it. Next time, launch **Viewer.app** directly.

Drop a folder onto the window or press **⌘O**. Viewer handles JPEG, HEIC, many camera RAW formats, animated GIFs, and videos supported by macOS.

[Keyboard shortcuts and user guide](docs/guide.md) · [Performance benchmarks](docs/benchmarks.md) · [How Viewer works](RECIPE.md) · [Unsplash photo credits](scripts/demo-photos.tsv)
