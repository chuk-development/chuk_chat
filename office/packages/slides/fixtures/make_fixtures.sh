#!/usr/bin/env bash
# Builds the pptx fixtures: python-pptx (basic, images_tables) and LibreOffice (libreoffice.pptx from an ODP).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
uv run --quiet --with python-pptx --with pillow python "$here/make_pptx.py" "$here"
python3 "$here/make_odp.py" "$here"
# LibreOffice needs its own profile dir and no display.
profile="$here/../../../../_scratch/office/slides/lo-profile"
mkdir -p "$profile"
env -u WAYLAND_DISPLAY -u DISPLAY soffice -env:UserInstallation="file://$(cd "$profile" && pwd)" --headless --convert-to pptx --outdir "$here" "$here/libreoffice.fodp" >/dev/null
ls -la "$here"/*.pptx
