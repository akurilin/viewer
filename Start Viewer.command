#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

# Finder can launch this from any directory. Rebuild only for a new checkout or edits.
binary=build/Viewer.app/Contents/MacOS/Viewer
if [[ ! -x "$binary" ]] || [[ -n "$(find Package.swift Sources Resources scripts/build.sh -newer "$binary" -print -quit)" ]]; then
    ./scripts/build.sh
fi
open build/Viewer.app
