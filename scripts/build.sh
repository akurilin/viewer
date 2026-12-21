#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
config=${1:-release}
swift build -c "$config"
app=build/Viewer.app
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Resources/Info.plist "$app/Contents/"
cp "$(swift build -c "$config" --show-bin-path)/Viewer" "$app/Contents/MacOS/"
if [[ -e Resources/Viewer.icns ]]; then
    cp Resources/{Viewer.icns,Landscape.png} "$app/Contents/Resources/"
fi
codesign --force --sign - "$app"

# Put a clickable app beside the launcher for everyday use without Terminal.
if [[ ! -e Viewer.app && ! -L Viewer.app ]]; then
    ln -s "$app" Viewer.app
fi
