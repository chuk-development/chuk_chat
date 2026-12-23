#!/usr/bin/env bash
# Makes the xlsx/ods fixtures: openpyxl writes one, LibreOffice converts it
# (LibreOffice also stores computed results, openpyxl does not).
set -euo pipefail
cd "$(dirname "$0")/.."
F=test/fixtures
mkdir -p "$F"
uv run --quiet --with openpyxl python scripts/make_fixtures.py "$F/budget_openpyxl.xlsx"
PROFILE="$(pwd)/../../../_scratch/office/sheets/lo-profile"
mkdir -p "$PROFILE"
LO=(soffice --headless "-env:UserInstallation=file://$PROFILE")
TMP="$(pwd)/../../../_scratch/office/sheets/fixtures-tmp"
rm -rf "$TMP" && mkdir -p "$TMP"
env -u WAYLAND_DISPLAY "${LO[@]}" --convert-to ods --outdir "$TMP" "$F/budget_openpyxl.xlsx" >/dev/null
cp "$TMP/budget_openpyxl.ods" "$F/budget_libreoffice.ods"
env -u WAYLAND_DISPLAY "${LO[@]}" --convert-to xlsx --outdir "$TMP" "$F/budget_libreoffice.ods" >/dev/null
cp "$TMP/budget_libreoffice.xlsx" "$F/budget_libreoffice.xlsx"
ls -la "$F"
