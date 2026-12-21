#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Package the one app Finder opens. Keep the previous link working for bookmarks.
app=Viewer.app
mkdir -p "$app/Contents/"{MacOS,Resources} build
if [[ ! -e build/Viewer.app && ! -L build/Viewer.app ]]; then
    ln -s ../Viewer.app build/Viewer.app
fi

swift build -c release
source_binary="$(swift build -c release --show-bin-path)/Viewer"
binary="$app/Contents/MacOS/Viewer"
cp Resources/Info.plist "$app/Contents/"
cp Resources/{Viewer.icns,Landscape.png} "$app/Contents/Resources/"
# Install a fresh executable so a running Viewer can finish using its old one.
install -m 755 "$source_binary" "$binary"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
touch "$app"

# Signing changes bytes, but the Mach-O UUID must match the release we just built.
build_id() {
    xcrun dwarfdump --uuid "$1" | awk '{print $2}'
}
expected="$(build_id "$source_binary")"
if [[ -z "$expected" || "$(build_id "$binary")" != "$expected" || ! build/Viewer.app -ef "$app" ]]; then
    echo "Viewer.app does not match the release build." >&2
    exit 1
fi
echo "Verified $PWD/$app ($expected)"
