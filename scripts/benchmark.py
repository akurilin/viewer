#!/usr/bin/env python3
"""Compare the working tree with a fixed Viewer revision on this Mac."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
from statistics import mean, median
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BASE = "4084b7665870cd2865e269537f20cc16e2737f44"
REPORT = ROOT / "build" / "benchmarks.json"
# Require both a relative and an absolute slowdown. Values are ms except counts and MiB.
SLOWDOWN = 1.30
FLOORS = {"folder": 40, "jump": 25, "scroll_p95": 4, "hitches": 1, "incomplete": 3, "direct": 12,
          "open": 10, "zoom": 15, "next": 8, "revisit": 3, "peak_rss": 96}


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def build(work, ref=None):
    # Swap only the entry point in disposable SwiftPM packages. Both builds get
    # today's driver, including when the reference commit predates the benchmarks.
    work.mkdir()
    inputs = ["Package.swift", "Sources", "Tests"]
    if ref:
        archive = subprocess.check_output(["git", "archive", ref, *inputs])
        subprocess.run(["tar", "-xf", "-", "-C", work], input=archive, check=True)
    else:
        shutil.copy("Package.swift", work)
        for folder in inputs[1:]:
            shutil.copytree(folder, work / folder)
    sources = work / "Sources/Viewer"
    (sources / "App.swift").unlink()
    for file in Path("scripts/benchmarks").glob("*.swift"):
        shutil.copy(file, sources)
    command = ["swift", "build", "--package-path", work, "-c", "release"]
    subprocess.run(command, check=True)
    return Path(output(*command, "--show-bin-path")) / "Viewer"


def compare(samples):
    failed = []
    print(f"{'Metric':<15} {'Base':>10} {'Working':>10} {'Limit':>10}  (ms, counts or MiB)")
    for metric in [*FLOORS, "scroll_max"]:
        base, current = ([s[metric] for s in samples[side]] for side in ("base", "working"))
        before, after = median(base), median(current)
        line = f"{metric:<15} {before:10.2f} {after:10.2f}"
        if metric not in FLOORS:
            print(line + "   advisory")
            continue

        def limit(value):
            return max(value * SLOWDOWN, value + FLOORS[metric])

        # One bad pass or one outlying reference should not fail a comparison.
        misses = sum(b > limit(a) for a, b in zip(base, current))
        regression = after > limit(before) and misses * 3 >= len(base) * 2
        print(line + f" {limit(before):10.2f}  " + ("FAIL" if regression else "ok"))
        if regression:
            failed.append(metric)
    return failed


def summarize(runs):
    # Count each photo once. The regression medians would understate the cost of
    # slower steps in a burst. Warm-ups and reference runs never enter this table.
    means = {key: mean(run[key] for run in runs) for key in ("folder", "jump", "direct", "open", "zoom")}
    for key in ("next", "revisit"):
        means[key] = mean(ms for run in runs for ms in run[key + "_steps"])
    totals = {key: sum(run[key] for run in runs)
              for key in ("scroll_steps", "hitches", "row_checks", "incomplete")}
    return dict(mean_ms=means, passes=len(runs), **totals)


def markdown(report):
    stats = report["summary"]
    workload = report["samples"]["working"][0]
    tiles = workload["tiles"]
    labels = {
        "folder": f"Open the folder and fill the first {tiles} thumbnails",
        "jump": f"Jump halfway down and fill {tiles} new thumbnails",
        "direct": "Open a 12 MP photo directly while its folder loads",
        "open": "Open a 12 MP photo from the grid",
        "zoom": "Zoom to original resolution",
        "next": "Advance one photo in a burst of 12 and 24 MP shots",
        "revisit": "Return to the previous photo in the same burst",
    }
    rows = [f"| {label} | {stats['mean_ms'][key]:.1f} ms |" for key, label in labels.items()]
    filled = stats["row_checks"] - stats["incomplete"]
    return "\n".join([
        f"**{workload['album_count']:,} photos** on an {report['chip']} with "
        f"{report['memory_bytes'] / 2**30:g} GB of memory, running macOS {report['macOS']}.",
        "",
        "| Action | Average time |",
        "| --- | ---: |",
        *rows,
        "",
        f"**{stats['hitches']} of {stats['scroll_steps']:,}** scroll steps took longer than "
        f"{workload['hitch_ms']:g} ms. All {tiles} thumbnails were ready after "
        f"**{filled} of {stats['row_checks']}** rows scrolled into view.",
        "",
        f"These are averages across {stats['passes']} runs with a warm file cache. "
        "Timing ends when Viewer updates the image layers, before the screen refreshes. "
        "[How we measure](https://github.com/akurilin/viewer/blob/main/docs/benchmarks.md)",
    ])


def update_readme(section):
    # Keep the rest of the README, including edits made while the suite ran.
    path = ROOT / "README.md"
    text = path.read_text()
    start, end = "<!-- benchmarks:start -->", "<!-- benchmarks:end -->"
    if text.count(start) != 1 or text.count(end) != 1 or text.index(start) > text.index(end):
        raise SystemExit("Expected one benchmark section in README.md. No changes made.")
    path.write_text(text[:text.index(start) + len(start)] + "\n" + section + "\n" + text[text.index(end):])
    print("Updated the performance table in README.md")


def main():
    os.chdir(ROOT)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", default=BASE, help="Local Git revision for the reference build")
    parser.add_argument("--pairs", type=int, default=6, help="Even number of measured pairs (at least four)")
    parser.add_argument("--update-readme", action="store_true",
                        help="Refresh the README performance section after a passing run")
    args = parser.parse_args()
    if args.pairs < 4 or args.pairs % 2:
        parser.error("Use an even number of pairs, at least four.")
    ref = output("git", "rev-parse", "--verify", "--end-of-options", args.baseline + "^{commit}")
    samples = {"base": [], "working": []}
    report = dict(baseline=ref, head=output("git", "rev-parse", "HEAD"),
                  dirty=bool(output("git", "status", "--porcelain")),
                  model=output("sysctl", "-n", "hw.model"), chip=output("sysctl", "-n", "machdep.cpu.brand_string"),
                  memory_bytes=int(output("sysctl", "-n", "hw.memsize")),
                  macOS=output("sw_vers", "-productVersion"), swift=output("swift", "--version"),
                  power=output("pmset", "-g", "batt").splitlines()[0], samples=samples)
    with tempfile.TemporaryDirectory(prefix="viewer-bench-") as directory:
        temp = Path(directory)
        binaries = {"base": build(temp / "base", ref), "working": build(temp / "working")}
        album = temp / "Album"
        album.mkdir()
        print("Preparing the shared album and warming both builds…", flush=True)
        # Pin the seed separately from either build so refreshing the README cannot
        # silently change the workload. ImageIO encoders may still differ across OSes.
        source = temp / "source.jpg"
        source.write_bytes(subprocess.check_output(["git", "show", f"{BASE}:docs/screenshots/photo.jpg"]))
        report["source_sha256"] = hashlib.sha256(source.read_bytes()).hexdigest()
        subprocess.run([binaries["working"], album, source], check=True)
        report["album_bytes"] = sum(file.stat().st_size for file in album.iterdir())

        # One process per pass resets Viewer and framework caches. Alternate order
        # to distribute changes in load, file cache warmth and temperature.
        for pair in range(args.pairs + 1):
            order = list(binaries) if pair % 2 else list(reversed(binaries))
            for side in order:
                result = json.loads(output(binaries[side], album))
                if pair:
                    samples[side].append(result)
            if pair:
                print(f"Pair {pair}/{args.pairs} complete", flush=True)

    report["summary"] = summarize(samples["working"])
    print("Regression check (medians)")
    report["regressions"] = compare(samples)
    REPORT.parent.mkdir(exist_ok=True)
    REPORT.write_text(json.dumps(report, indent=2) + "\n")
    print("Raw passes and averages saved to build/benchmarks.json")
    if any(s["thermal"] >= 2 for runs in samples.values() for s in runs):
        raise SystemExit("Thermal pressure was serious or critical. Let the Mac cool and repeat.")
    if report["regressions"]:
        raise SystemExit("Performance regression: " + ", ".join(report["regressions"]))

    section = markdown(report)
    REPORT.with_suffix(".md").write_text(section + "\n")
    print(f"\n{section}\n\nSaved to build/benchmarks.md")
    if args.update_readme:
        update_readme(section)


if __name__ == "__main__":
    main()
