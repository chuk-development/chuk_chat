#!/usr/bin/env bash
# Build the import fixtures in test/fixtures (python-docx + LibreOffice, headless).
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=test/fixtures
mkdir -p "$OUT"
uv run --quiet --with python-docx python scripts/make_fixtures.py "$OUT"
# LibreOffice: an HTML page and a flat ODT (footnote + comment) -> docx and odt.
PROFILE="$(pwd)/../../../_scratch/office/docs/lo-profile"
mkdir -p "$PROFILE"
LO="soffice -env:UserInstallation=file://$PROFILE --headless --norestore"
env -u WAYLAND_DISPLAY $LO --convert-to docx:"MS Word 2007 XML" --outdir "$OUT" "$OUT/lo_source.html" >/dev/null
mv -f "$OUT/lo_source.docx" "$OUT/lo_from_html.docx"
env -u WAYLAND_DISPLAY $LO --convert-to docx:"MS Word 2007 XML" --outdir "$OUT" "$OUT/lo_notes.fodt" >/dev/null
env -u WAYLAND_DISPLAY $LO --convert-to odt --outdir "$OUT" "$OUT/lo_notes.fodt" >/dev/null
ls -la "$OUT"
