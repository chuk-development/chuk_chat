---
name: typst
description: Make a PDF, a Word file or an image from Typst markup with the typst CLI, check the page layout, and send the file. Use for a letter, Brief, CV, Lebenslauf, report, Bericht, invoice, Rechnung, handout, poster, a nicely typeset document, or when the user says "Typst" or wants a PDF with good layout.
metadata:
  version: "1.0"
---

# Typst documents

Typst is a markup language for typeset documents. The `typst` CLI is
installed (`/usr/local/bin/typst`, version 0.13.1). `pandoc` (3.9) reads
Typst too, for a Word file. Do the work with `run_command`, then send the
file with `send_file_to_user`.

If `typst --version` fails, this computer has no typst. Then use the
`document-authoring` skill instead.

## 1. Write the source

Write `doc.typ` in the workspace (a folder per document is good, for example
`docs/letter/`). Images, CSV and JSON next to it can be used:
`#image("plot.png", width: 80%)`, `#csv("data.csv")`, `#json("data.json")`.

A good start:

```typst
#set page(paper: "a4", margin: 2cm)
#set text(font: "Liberation Sans", size: 11pt, lang: "de")
#set par(justify: true, leading: 0.65em)

= Title

Text.
```

Packages from Typst Universe work (`#import "@preview/cetz:0.3.4"`). The first
use downloads them; the network must be on.

## 2. Compile

```bash
cd docs/letter && typst compile --root . doc.typ doc.pdf
```

* `--root .` lets the document read files of its folder and below.
* PNG: `typst compile --format png --ppi 144 doc.typ 'page-{p}.png'`.
* SVG: `typst compile --format svg doc.typ 'page-{p}.svg'`.
* Word: `pandoc -f typst -t docx -o doc.docx doc.typ`. Pandoc knows less
  than typst: simple layout only.

An error names the line. Fix the source and compile again. Do not stop at
"I will fix it".

## 3. Check the pages

Count the pages and look at the last one. A last page with only a few lines
looks bad:

```bash
python3 - <<'PY'
import pypdfium2 as pdfium
pdf = pdfium.PdfDocument("doc.pdf")
page = pdf[len(pdf) - 1]
tp = page.get_textpage()
low = min((tp.get_rect(i)[1] for i in range(tp.count_rects())), default=page.get_height())
print("pages", len(pdf), "last page filled", round(100 * (page.get_height() - low) / page.get_height()), "%")
PY
```

Last page under about 15 % filled: make the margins smaller
(`#set page(margin: 1.5cm)`), the text smaller (`#set text(size: 10pt)`) or
the spacing tighter (`#set par(leading: 0.55em)`), and compile again.

No `pypdfium2`? `pdfinfo doc.pdf` (poppler) gives the page count.

## 4. Send

`send_file_to_user` with the PDF (or the DOCX / PNG). Say in one sentence
what is in it. Do not paste the Typst source into the chat unless the user
asks for it.
