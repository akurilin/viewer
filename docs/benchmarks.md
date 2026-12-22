# How quickly can I browse a folder?

Run `./scripts/benchmark.py` from a full Git clone on a Mac with Xcode and Python 3. Plug in, keep Low Power Mode off and pause heavy background work. The runner builds two release versions, browses a temporary album without opening windows, and saves all measured passes to `build/benchmarks.json`. Allow a few GB of free space for the builds and album. Everything runs locally and the temporary directory is removed on exit.

## Refresh the README

Run `./scripts/benchmark.py --update-readme` to measure the current build and refresh [How fast is it?](../README.md#how-fast-is-it) after a passing run. Only the text between the benchmark comments changes. Review the diff before committing. A normal run leaves the README alone.

Every successful run prints a Markdown table and saves it to `build/benchmarks.md` for reuse. The JSON report includes the same averages in `summary.mean_ms` and the raw observations in `samples`.

- The table uses arithmetic means for the current build. It excludes the reference build and warm-ups.
- Each pass contributes one measurement per action, except for arrow keys. Those rows average all 11 steps in each direction per pass, giving 66 observations per direction by default.
- The scrolling figures count slow intervals and fully populated views across all passes. They include every measured step and row check.
- The regression check below uses medians so occasional spikes have less influence on the pass or fail decision.

## How much do timings vary?

These are example medians from a six-pair calibration on an M2 Max with 64 GB of memory, macOS 27.3.1 and Swift 6.4.4. Both builds used the same [app source](https://github.com/akurilin/viewer/commit/4084b7665870cd2865e269537f20cc16e2737f44). The two columns show how much the measurements can differ even without a code change.

| Action | Reference | Working tree | Absolute threshold |
| --- | ---: | ---: | ---: |
| Open a 2,000-file folder and fill the first 15 thumbnails | 176.6 ms | 170.6 ms | 40 ms |
| Jump halfway down and fill 15 unseen tiles | 86.2 ms | 90.4 ms | 25 ms |
| Scroll interval, 95th percentile | 20.6 ms | 20.6 ms | 4 ms |
| Intervals longer than 50 ms per 120 steps | 0 | 0 | 1 |
| Incomplete views at 30 row boundaries | 0 | 0 | 3 |
| Open an unseen photo directly while its folder loads | 27.7 ms | 27.8 ms | 12 ms |
| Open the first photo from the grid | 19.8 ms | 20.2 ms | 10 ms |
| Zoom to the original 4,032 pixels across | 35.8 ms | 34.9 ms | 15 ms |
| Advance through a burst, per photo | 17.4 ms | 17.1 ms | 8 ms |
| Go back through the same burst, per photo | 0.73 ms | 0.76 ms | 3 ms |
| Peak resident memory per process | 613.4 MiB | 613.3 MiB | 96 MiB |

## How a regression is decided

After `./scripts/check.sh` finishes, run the suite for changes that affect browsing performance. The reference is pinned to `4084b76` so a series of small slowdowns can accumulate into a visible regression. The working build includes uncommitted changes to the app.

- Both builds get one discarded warm-up pass. Each of six measured pairs runs in fresh processes, alternating which build goes first.
- A metric fails if the working median exceeds the reference by **both** 30% and the absolute increase in the table, and at least four of six pairs individually cross both thresholds. For other sample counts the rule is at least two thirds. The worst scroll interval is reported for investigation only.
- A regression, failed scenario or serious thermal pressure results in a nonzero exit. Check the raw passes and repeat on a quiet Mac before acting on a failure. The JSON records the revisions, hardware, power state, toolchain, seed checksum and album size.
- Use `./scripts/benchmark.py --baseline HEAD --pairs 10` to isolate an uncommitted change. For a noise check, run it from a clean checkout. Keep the pinned reference for routine checks. When moving it forward, record the comparison and reason in the commit.

## What stays fixed

The runner uses the same SwiftPM release configuration and benchmark entry point for both builds. It generates one shared album under the macOS temporary directory, about 900 MiB on the calibration Mac. A pinned copy of the [Vestrahorn demo photo](../scripts/demo-photos.tsv), deterministic crops and seeded grain produce 100 variants repeated at 2,000 distinct paths. Each block includes eight 12 MP and four 24 MP JPEGs. The remaining images are 800 × 600. The mix includes 1,920 JPEGs, 40 PNGs and 40 HEICs, alternating EXIF orientations and requests for embedded previews. ImageIO output can vary by macOS version.

The driver opens a real Browser in a hidden 1,188 × 645 point window at 2×. It checks filenames and image layers, accepts an initial thumbnail for the grid, and waits past that placeholder for the photo view. It presses Z to request original pixels, then steps forward 11 times and back 11 times, starting each step when the preceding photo is ready. Each pass records the individual steps and the median in each direction.

Scrolling advances a quarter row per input at a target of 60 inputs per second. Intervals include the pacing delay, AppKit layout and main-loop callbacks. After a stall the driver keeps every offset. It checks for missing thumbnails after every full row and waits for the last view to fill before jumping.

These measurements cover app work through layer updates with warm filesystem caches. They exclude launch time, cold disk reads and the time until the display presents a frame. A hidden window also changes how macOS schedules video playback, so the [scrubbing demo](../README.md) illustrates the gesture without setting a video timing target.
