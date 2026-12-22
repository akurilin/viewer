#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Keep the source photos out of Git. Reuse them when iterating on the screenshots.
cache=build/screenshots
mkdir -p "$cache" docs/screenshots
demo=$(mktemp -d "$cache/run.XXXXXX")
trap 'rm -rf "$demo"' EXIT
album="$demo/Iceland"
mkdir -p "$album"/{Favorites,Prints,Selects}
while IFS=$'\t' read -r name photographer page url; do
    photo="$cache/${url##*/}.jpg"
    if [[ ! -s "$photo" ]]; then
        echo "Downloading $name by $photographer"
        curl -fsSL --retry 3 "$url?w=2400&fm=jpg&q=85" -o "$demo/download"
        mv "$demo/download" "$photo"
    fi
    ln "$photo" "$album/$name"
done < <(tail -n +2 scripts/demo-photos.tsv)

# Compile the real views with a windowless entry point in place of the app launcher.
sources=()
for file in Sources/Viewer/*.swift; do
    [[ "$file" == Sources/Viewer/App.swift ]] || sources+=("$file")
done
xcrun swiftc -parse-as-library "${sources[@]}" scripts/Screenshots.swift -o "$demo/capture"
"$demo/capture" "$album" docs/screenshots
