#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Leave the verified release ready in Finder, without opening any windows.
swift test
./scripts/build.sh
