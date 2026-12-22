# Viewer

**A fast, native photo and video viewer for macOS.** Drag a folder from Finder onto Viewer to browse thousands of shots without importing them. Open a single photo and it appears while Viewer finds the rest of the folder.

![Viewer showing 15 photos from an Iceland road trip in a single grid](docs/screenshots/grid.jpg)

## Find the shot you remember

**One trip, five folders.** Press **⇧⌘S** to see photos and videos from every subfolder in one grid. When you find the shot, right-click it and choose **Go to Folder** to see what else you took there.

**Find a moment without opening the video.** Hover over a clip to play it silently. Drag left or right along the bottom of the thumbnail to scrub. Let go to keep watching from there.

![A pointer scrubs forward and backward through a puffin video between two Iceland photos in the grid](docs/screenshots/scrub.gif)

<sub><a href="https://commons.wikimedia.org/wiki/File:Atlantic_puffins_(Fratercula_arctica)_in_Iceland.webm">Atlantic puffins in Iceland</a> by buffy goodman, via The Nature Box (<a href="https://creativecommons.org/licenses/by/3.0/">CC BY 3.0</a>). Excerpt cropped and sampled for the demo.</sub>

**Which frame is sharpest?** Use **←** and **→** to flip through a burst. Viewer gets the next shot ready while you look at this one. Press **Z** to check focus and **Esc** to land back on the same shot in the grid.

![Viewer displaying Luca Micheli’s photograph of Vestrahorn reflected in wet sand at dusk](docs/screenshots/photo.jpg)

## Keep the good ones

Shift-click a range or Command-click individual files. Drag your picks into a Finder folder to **move the originals**. Viewer picks up changes in Finder, so you can keep browsing as files arrive or move.

Select the rejects and press **⌘Delete** to send them to the Mac’s Trash. **⌘Z** restores the whole group to its original folders. Undo is available until you quit Viewer.

## Get started

You’ll need **macOS 14 or later** and **Xcode**. [Download the source](https://github.com/akurilin/viewer/archive/refs/heads/main.zip), unzip it, and double-click **Start Viewer.command**. It builds the app and opens it. Next time, launch **Viewer.app** directly.

Drop a folder onto the window or press **⌘O**. Viewer handles JPEG, HEIC, many camera RAW formats, animated GIFs, and videos supported by macOS.

[Keyboard shortcuts and user guide](docs/guide.md) · [Performance benchmarks](docs/benchmarks.md) · [How Viewer works](RECIPE.md) · [Unsplash photo credits](scripts/demo-photos.tsv)
