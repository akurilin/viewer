#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

command -v ffmpeg >/dev/null || { echo "Install FFmpeg to render the scrub demo." >&2; exit 1; }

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

# Excerpt of buffy goodman's Atlantic puffins in Iceland (CC BY 3.0, see README).
if [[ ! -s "$cache/puffins.webm" ]]; then
    curl -fsSL --retry 3 'https://upload.wikimedia.org/wikipedia/commons/5/51/Atlantic_puffins_%28Fratercula_arctica%29_in_Iceland.webm' -o "$demo/clip"
    mv "$demo/clip" "$cache/puffins.webm"
fi
mkdir "$demo/Clips"
ln "$album"/02* "$demo/Clips/1.jpg"
ln "$album"/08* "$demo/Clips/3.jpg"
ffmpeg -loglevel error -ss 12 -i "$cache/puffins.webm" -t 29 -an -vf 'scale=1280:-2' \
    -c:v libx264 -pix_fmt yuv420p -preset veryfast -g 6 -crf 19 "$demo/Clips/2.mp4"

# Compile the real views with a windowless entry point in place of the app launcher.
sources=()
for file in Sources/Viewer/*.swift; do
    [[ "$file" == Sources/Viewer/App.swift ]] || sources+=("$file")
done
xcrun swiftc -parse-as-library "${sources[@]}" scripts/Screenshots.swift -o "$demo/capture"
# Set the photo overlay for this process only, without changing the app's preferences.
"$demo/capture" "$album" docs/screenshots -showPhotoInfo YES
# Use a single palette so the still images beside the clip don't flicker.
ffmpeg -loglevel error -y -framerate 12 -i "$demo/%03d.png" \
    -filter_complex 'scale=900:-2:flags=lanczos,format=rgb24,split[a][b];[a]palettegen[p];[b][p]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle' \
    -loop 0 docs/screenshots/scrub.gif
