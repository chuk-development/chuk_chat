# Proposal: Office documents (Docs, Sheets, Slides) with E2E and AI editing

Plane: CHAT-407. Status: proposed, not built.

## Goal

Chuk Chat users get documents like Google Docs: Docs, Sheets and Slides.
The owner sets these requirements:

- End-to-end encrypted. The server never sees plaintext.
- Offline-first. Each device keeps a local copy. A central server syncs
  the changes and keeps the history.
- Version history, with each AI change shown as its own step.
- Share links, also with a password.
- Import of Google Docs and Microsoft Office files. Export back to
  docx, xlsx, pptx and pdf.
- The AI reads and edits the documents through tool calls.
- Web and Flutter show the same editor and look the same.
- **No own office format.** We do not maintain a file format. We use the
  JSON model of an editor or engine that other people maintain.

## Decisions

### One TypeScript editor bundle

The editors are one TypeScript bundle. The web app loads it directly.
The Flutter app loads the same bundle in a WebView. The app already has
WebViews on all platforms: `flutter_inappwebview`, and `webview_all_linux`
on Linux (see `pubspec.yaml`). Thus web and app look the same, and we
write each editor one time.

Flutter does these tasks: open, list, share, encrypt keys, offline store.
The bundle does these tasks: edit, render, import, export, AI tools.
A small message bridge connects the two (the same pattern as the Home page
bridge, `docs/HOME_HTML.md`).

### Data model per type

| Type | Model (not ours) | Import | Export |
|---|---|---|---|
| Docs | ProseMirror/TipTap JSON in Yjs (`y-prosemirror`) | docx, odt with pandoc-wasm | docx, odt with pandoc-wasm; pdf with Typst |
| Sheets | IronCalc cell model (Rust, MIT/Apache, WASM) in a Yjs map | xlsx with IronCalc | xlsx with IronCalc |
| Slides | PPTist JSON (fixed canvas, elements with x, y, w, h) in Yjs | pptx with pptxtojson (MIT) | pptx with pptxgenjs (MIT) |

Each document is one Yjs document. Yjs merges offline edits without
conflicts.

### Typst as layout and export engine

The owner asked for Typst (2026-12-22). Typst does the page layout, not the
editing:

- The source of truth stays the TipTap JSON in Yjs. Real-time edits,
  offline merge, AI tools and history work on it.
- A converter makes Typst markup from the JSON. Typst sets the pages:
  page breaks, headers, footers, page numbers.
- Typst runs in the browser as WASM (typst.ts, Apache-2.0) and natively in
  Flutter (Rust). Thus the pages look the same in web, app and PDF.
- PDF export comes from Typst. `doc_render` for the AI also uses Typst.
- Typst is not the edit format: users do not want to type markup, and a
  set page has no clean mapping back to the markup. Power users can show
  the Typst source and export `.typ`.
- Slides can also go through Typst for PDF export.

### Import and export

- All conversion runs in the client (WASM), because the server must not
  see plaintext.
- Import is lossy. This is normal: Google Docs also loses parts on import.
  - Docs lose: tracked changes, fields, complex sections.
  - Sheets lose: charts, pivot tables, macros.
  - Slides lose: themes, master slides, animations. pptx import is the
    weakest part. The pptxtojson authors say that its styling is not yet
    ready for production.
- Google files: Google exports them as docx, xlsx and pptx. Thus one import
  path per type covers Google and Microsoft.
- **Cost trap:** the Google Drive scope `drive.readonly` is "restricted".
  It needs a yearly CASA security audit, which costs thousands. Use the
  Google Picker with the `drive.file` scope. That scope needs no audit.
- Check the licenses before the build: pandoc is GPL, PPTist is (to be
  verified) AGPL.

### Encryption and sync

- Each document has a random document key (AES-256-GCM).
- The client encrypts each Yjs update and each snapshot with that key.
- The server stores only encrypted updates and encrypted snapshots, in
  order. It is a blind relay, like the Agents relay
  (`wss://api.chuk.chat/v2/relay/ws`).
- The owner keeps the document key in the user's E2E key store, like the
  chat payloads (`docs/CHAT_PAYLOAD_FORMAT.md`).
- Offline: the client keeps the Yjs state in its local store and sends the
  queued updates when it is online again (same idea as
  `docs/OFFLINE_SEND.md`).

### Version history

- A version is an encrypted snapshot plus the updates after it.
- Each AI tool call is one Yjs transaction with the origin `ai`. The history
  shows "AI changed rows 4 to 9", and the user can undo one AI step.
- Optional suggestion mode: AI changes stay as suggestions until the user
  accepts them.

### Share links

- Link without password: `https://docs.chuk.chat/d/<id>#k=<key>`. The key is
  in the URL fragment. The browser does not send the fragment to the server.
- Link with password: the server stores the document key, wrapped with a key
  from Argon2id(password, salt). The link has no key. The reader types the
  password, and the client unwraps the key. The server never sees the
  password or the key.
- Write access: each document has an Ed25519 key pair for writing. An edit
  link holds the private key. The server accepts an update only with a
  valid signature. A view link has no signing key, so it cannot write.
- Revoke: make a new document key and a new signing key, and send new links
  to the people that keep access.

### AI tool calls

The AI never sees the raw JSON or XML. It gets a short text view with
stable IDs, and semantic tools.

Read:

- Docs: Markdown with block IDs, for example `[b12] ## Costs`.
- Sheets: `sheet_overview` (sheets, used ranges, header rows) and
  `read_range("Costs!A1:F40")` (value and formula for each cell).
- Slides: a list of elements for each slide: `id, type, x, y, w, h, text`.

Write:

- Docs: `doc_replace_block(id, markdown)`, `doc_insert_after(id, markdown)`,
  `doc_find_replace`.
- Sheets: `sheet_set_cells(range, 2D array of values and formulas)`,
  `sheet_format(range, style)`, `sheet_insert_rows`.
- Slides: `slide_add(layout)`, `slide_set_element(id, props)`,
  `slide_delete_element(id)`.

The tools run in the client, in the editor bundle. Thus the server does not
see plaintext. The model sees the text, as it does in chat.

The tool result returns errors so that the AI can correct itself:
`#REF!`, text that overflows its box, an element outside the slide.

The tools come through the skill system (section "Agent Skills" in
`CLAUDE.md`). They load only when a document is open.

### How the AI sees the layout

1. Text checks first, because they are cheap: overflow, overlap, empty
   placeholders, contrast.
2. Images only when necessary: `slide_render(n)` and `doc_render(page)`
   render a PNG in the client and give it to the model as an image. This is
   mostly for Slides. Sheets almost never need it.

## Open items

1. Test import with real files: docx, xlsx and pptx from Google and from
   Microsoft Office. Measure what arrives.
2. Verify the licenses of pandoc-wasm, IronCalc, PPTist and pptxtojson.
3. Check the size of the WASM parts (pandoc-wasm is large). Load them only
   when the user imports or exports.
4. Decide the server storage: a Supabase table for snapshots, or the
   api_server relay with its own store.
