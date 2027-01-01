#!/bin/sh
# Draws assets/icon.png (1024 px) from assets/icon.svg. Run only after changing the drawing. Needs macOS.
set -eu
cd "$(dirname "$0")/.."
sips -s format png assets/icon.svg --out assets/icon.png >/dev/null
