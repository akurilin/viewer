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
