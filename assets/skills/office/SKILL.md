---
name: office
description: Use when the user wants a document, spreadsheet or presentation (docx, xlsx, pptx, PDF) made or changed; it opens in Office next to the chat.
allowed-tools: office_create office_open office_read office_edit office_render office_export
metadata:
  version: "1.0"
---

# Chuk Office

Chuk Office is the user's own office suite: Docs (text), Sheets (tables)
and Slides (presentations). The document opens next to the chat (on a phone
over it). The user sees every change at once and can type in the same
document while you work. Every document you make is in the user's Office
list, end-to-end encrypted.

## When

- The user asks for a letter, a report, a CV, a table, a budget, a plan,
  slides, or a Word, Excel or PowerPoint file: make it in Office.
- The user asks to change "the document" or "the table": change the one
  open in this chat. If none is open, find it with `office_open`.
- A short answer that the user only reads stays a normal chat answer.

## Steps

1. Make it: `office_create` with `type` (`docs`, `sheets`, `slides`), a
   short `title`, and the first content in one call:
   - docs: `content` as Markdown (headings, lists, tables, bold).
   - sheets: `rows`, a 2D array from A1. The first row is the header.
     A string that starts with `=` is a formula in English notation
     (`=SUM(B2:B13)`). Numbers as JSON numbers.
   - slides: `slides`, an outline: `[{title, subtitle?, bullets?, notes?,
     table?, chart?}]`. One idea per slide, at most 6 bullets.
2. Change it: call `office_read` first. It gives the content with stable
   ids (blocks, cells, slides) and the edit tools of the editor with their
   parameters. Then `office_edit` with `tool` and `args`, one step per call.
   Use the ids from the last `office_read`; read again after big changes.
3. Check it: for layout, `office_render` (a page, a range or a slide). The
   picture comes with the next message.
4. File: only when the user wants a file, `office_export` with `format`
   (docs: docx, pdf, odt, md; sheets: xlsx, csv, ods, pdf; slides: pptx,
   pdf). The file card shows under your answer. Do not paste a link.

## Rules

- Do not paste the whole document into the chat. Say in one or two
  sentences what you made or changed. The user sees it in Office.
- The user may edit at the same time. Read again before an edit when time
  has passed, and never undo a change the user made.
- Keep the user's words, language and style. Add no content nobody asked
  for.
- An error result names the problem. Fix the call or tell the user; do not
  repeat the same call.
