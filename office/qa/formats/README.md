# Chuk Office: format test matrix (`office/qa/formats`)

Tests every import and export format of Docs, Sheets and Slides from front to
back and writes the result to `MATRIX.md` (feature x format x import / export /
round trip, pass rates, ranked bug list with repro steps).

This folder only tests the packages; it never changes them. It imports their
source by relative path, like their own tests do, and uses each package's own
`node_modules` (Vitest aliases in `vitest.config.ts`).

## Commands

```bash
npm install
npm test               # everything: corpus, import/export, browser exports, LibreOffice comparison, MATRIX.md
npm test -- --no-corpus  # reuse the corpus of the last run
npm run test:strict    # same, exit 1 when any check failed
npm run corpus         # only (re)build the corpus
npm run matrix         # only rewrite MATRIX.md from the last results
QA_ONLY='^docx_table' npm test -- --no-corpus   # limit to files whose name matches
```

`npm test` exits 0 when the harness ran, also when checks failed: failures are
findings and go into `MATRIX.md`. A full run takes 30 to 60 minutes on the
shared build machine (LibreOffice is slow with chart-heavy pptx; its
conversions are cached by file hash in `_scratch/office/qa/formats/lo-cache`).

## Pipeline

1. `scripts/corpus.mjs` builds the corpus in `_scratch/office/qa/formats/corpus/<format>/`
   and `manifest.json`:
   - `corpus/gen_docx.py`: Word-like docx written as raw OOXML, one file per
     feature plus a kitchen sink (headings, fonts, colours, nested lists,
     numbering restarts, merged tables with borders, inline and floating
     pictures, header/footer with PAGE/NUMPAGES, first page different,
     footnotes, endnotes, comments with replies and resolved state, tracked
     changes, TOC field, page setup, landscape section, columns, links,
     bookmarks, OMML equations, text box, emoji, RTL, CJK, page breaks, a
     16-page document).
   - `corpus/gen_xlsx.py` (openpyxl): five-sheet workbook (cross-sheet and
     named formulas, errors, German € / % / date formats, merges, styles,
     conditional formats of five kinds, five validation kinds, notes,
     hyperlinks, a picture, frozen panes, hidden rows/columns/sheet,
     protection), one chart of each kind, CSE and dynamic arrays, a 300-column
     and a 20 000-row sheet.
   - `corpus/gen_pptx.py` (python-pptx + raw XML): 18 slides, one feature each
     (layouts, bullets and numbering, autofit, 16 shape presets, cropped
     picture, merged table, ten chart kinds, notes, transitions, animations,
     hidden slide, group, comparison and section layouts, video, link,
     background, emoji/RTL/CJK) with sections; a 4:3 deck.
   - pandoc (`corpus/src/rich.md` to docx/odt/html), LibreOffice 24.2 headless
     (`corpus/src/lo_rich.fodt` and `lo_calc.fods` with a DataPilot pivot to
     docx/odt/html/xlsx/ods; re-saves of the generated files; pptx to odp),
     txt and csv in UTF-8, UTF-8 BOM, CRLF, UTF-16LE, Windows-1252 with `;`
     `,` tab and `|`.
   - `fixtures/`: small files from the Apache POI test corpus saved by real
     Word, Excel and PowerPoint (Apache-2.0, each < 110 KB).
2. Vitest projects `docs`, `sheets`, `slides` (`tests/*.test.ts`, `tests/lib/`):
   import, feature checks against known content, export to every target,
   re-import, two round trips in the source format. Docs runs the
   conversion layer with the same calls as `DocsEditor.importFile/exportFile`;
   Sheets runs the real `SheetsController.importFile/exportFile`; Slides runs
   `importPptx` + `applyImport` and `exportPptx` like `SlidesEditor`.
   Reference text for Docs: `pandoc -t plain`; reference values for Sheets:
   LibreOffice's own calculation of the original (csv of every sheet).
3. Playwright (`e2e/browser.spec.ts`, headless system Chrome, harness page in
   `harness/` on port 5195): Slides vector PDF and PNG per slide; Sheets print
   HTML to PDF.
4. Vitest project `compare`: LibreOffice opens every export (pdf, txt, csv),
   text and values compared with ours, page counts and blurred page renders
   compared with LibreOffice's rendering of the original (side-by-side review
   images in `_scratch/office/qa/formats/out/review/`), PDF text extraction and
   embedded fonts (`pdftotext`, `pdffonts`).
5. `scripts/matrix.mjs` writes `MATRIX.md`; `findings.json` holds bugs found by
   reading code and the app that no single check shows.

Results: `_scratch/office/qa/formats/results/*.json` (every check with
expected, actual and steps), exports and re-import summaries in
`_scratch/office/qa/formats/out/<family>/<file>/`.

## Rules kept

Headless only (LibreOffice headless, Chrome headless, no display variables).
No identity in requests (the POI fixtures were fetched once with plain curl).
No `.env`. Nothing in the packages or the app is changed.

## Dependencies and licenses

| Package / tool | License | Use |
|---|---|---|
| vitest, vite, @vitejs/plugin-react | MIT | test runner, harness page |
| happy-dom | MIT | DOM for the Docs conversion code |
| @playwright/test | Apache-2.0 | headless Chrome (system Chrome, no download) |
| pngjs | MIT | PNG decode |
| pixelmatch | ISC | page image diff |
| typescript, @types/node | Apache-2.0 / MIT | dev |
| openpyxl, python-pptx, Pillow, lxml (via `uv run --with`) | MIT / MIT / MIT-CMU / BSD | corpus generation |
| LibreOffice 24.2 (CLI), pandoc (CLI), poppler-utils (CLI), ImageMagick (CLI), ffmpeg (CLI) | MPL-2.0 / GPL-2.0+ / GPL-2.0 / ImageMagick / LGPL | separate programs only |
| Apache POI test files (`fixtures/`) | Apache-2.0 | real Office files |
