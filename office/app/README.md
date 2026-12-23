# @office/app: the Chuk Office shell

The product shell of Chuk Office (Plane CHAT-407): home page with the file
list, the editor frame (title bar, ribbon, panes, status bar), share dialog,
version history, themes, settings and the bridge to the Flutter app. The
editors, sync, crypto and AI are the real packages under `office/packages/`,
wired in through `src/integration/` (see "Integration"). Look:
`office/mockup/DESIGN.md`; this app reuses the tokens, shadcn components and
office components of `office/mockup/web`.

## Commands

```bash
npm install          # also `npm install` in ../server and each ../packages/* (own node_modules)
npm run dev:all      # server (office/server) on 8787 + app on http://localhost:5180;
                     # a busy 8787 moves the server to the next free port (printed)
npm run dev          # app only (needs a server: VITE_OFFICE_SERVER=ws://localhost:8787)
npm run build        # tsc -b + vite build -> dist/
npm run size         # bundle sizes of dist/ (table below)
npm test             # Vitest (unit: stores, command maps, themes, bridge, adapters, templates)
npm run test:e2e     # Playwright, headless system Chrome (channel "chrome"): starts a real
                     # office server on a random port (e2e/global-setup.ts), builds dist-e2e
                     # in mode "e2e" and serves it on :5190
OFFICE_E2E_SLOW=3 npx playwright test --workers=1   # a machine under heavy load: longer waits
npm run shots        # only the screenshot spec -> _scratch/office/app/*.png
npm run lint         # oxlint
UPDATE=1 npx vitest run src/commands/markdown.test.ts   # regenerate COMMANDS.md
node scripts/look.mjs <outDir> name=/path[@WxH] ...     # quick shots of a running dev server
```

Test hooks (`window.__chukOffice`: `api`, `doc`, `awareness`, `opened`,
`shellCommands`, `Y`; `window.__chukOfficeServer`, `window.__chukOfficeTestModel`)
exist only in the dev server and in `--mode e2e` builds, never in `npm run build`.

Server URL at run time: `window.__chukOfficeServer` (tests, host app), then
`localStorage["chuk-office.server"]`, then `VITE_OFFICE_SERVER`, then
`ws://localhost:8787`. `OFFICE_SYNC_ROOT=<dir with crypto/ sync/>` (Vite,
Vitest, e2e, dev:all) runs against another copy of crypto + sync + its
sibling `server/`, e.g. a known-good snapshot while those packages change.

## Structure

```
src/
  main.tsx, App.tsx          start, routes, bridge wiring, ?theme= deep link
  pages/                     HomePage, EditorPage (the frame), SettingsPage, NewDocPage
  components/
    ui/                      shadcn (new-york, neutral) + sonner toaster
    shell/                   TitleBar, RibbonTabs, ribbon/ (renderer, primitives),
                             StatusBar, Backstage (Datei), ShareDialog, ThemeMenu, Ask
                             (input dialogs for commands), EditorContextMenu, CommandSearch (title
                             search + Alt+Q palette), NotificationBell, CompareView (version compare),
                             panes/ (History, Comments, Info, header)
    home/                    Sidebar (folder tree, drag and drop, storage), TemplateGallery (row, grid,
                             categories), DocViews (list, grid, selection, sort, offline mark), dialogs
    preview/                 template/page/sheet/slide renderings (thumbnails, placeholders)
  commands/
    maps.ts                  THE COMMAND MAPS (one per app + shared + shell)
    ribbon.ts                ribbon layout per app and tab, phone toolbar
    shortcuts.ts             shortcut parsing and matching (from the maps)
    markdown.ts              renders COMMANDS.md
    palette.ts               every ribbon + shell command as a searchable entry (palette, title search)
  integration/               the ONLY place that imports @office/* packages (see "Integration")
    types.ts                 contract types + AppEditorApi (the shell's view of an editor)
    adapter.ts               wrapApi: shell command ids -> package commands, state, "Folgt"
    crypto.ts  sync.ts  docs.tsx  sheets.tsx  slides.tsx  ai.tsx  templates.ts  auth.ts
    editors.ts               app id -> lazy editor adapter
    comments.ts              CommentsApi; shell threads for Sheets/Slides (map "officeComments")
    follow.ts                follow mode helper
    sharing.ts               contacts sources, sharing backend lookup (sync functions by name), safety numbers
    offline.ts               offline state per document, storage of the device / account
    diff.ts                  version compare: word diff (Docs), cell diff (Sheets), element diff (Slides)
    print.ts                 print through the export path (PDF pages / slides, sheet print area)
    versionCopy.ts           a new document from an old version
    slideThumb.tsx           read-only slide renderer for the compare view
  stores/                    settings (localStorage), documents (IndexedDB index, folder tree, sort,
                             bulk, owner adoption), notifications (bell), contacts, links (expiry)
  themes/themes.ts           all theme token sets, applyTheme, contrast
  bridge/                    Flutter host bridge (protocol.ts, bridge.ts)
  lib/                       apps (types, import routing), templates, mentions, store helper
  lib/i18n/                  de.ts (German, the default), en.ts (complete English), ribbon.en.ts
                             (English for every German command/ribbon label), index.ts (t, useT, trLabel)
e2e/                         Playwright specs (real server: global-setup.ts; collab, ribbon,
                             export, home, settings, a11y, shots)
QA.md                        bugs found and fixed, what is left
COMMANDS.md                  generated table of every command id (for the editor agents)
```

## Routes

| Route | Page |
|---|---|
| `/` | Start: new from blank or template, all files |
| `/recent`, `/shared`, `/starred`, `/trash`, `/folder/:id` | file views (folders nest; breadcrumb and subfolders on top) |
| `/templates` | template gallery with categories |
| `/new/:app?template=<id>&folder=<id>` | creates a document and opens it |
| `/d/:docId` | editor frame; a share link fragment (`#k=…`, `#p=1…`) adds the document to the index (password page for `#p=1`), then the fragment is removed from the address bar |
| `/settings` | theme, language, profile, default font, AI, shortcuts |

Editor deep links (screenshots, host app): `?pane=ai|comments|history|info|none`,
`?tab=<ribbon tab>`, `?backstage=info|new|open|export|...`, `?dialog=share|palette`,
`?thread=<comment id>` (opens the comments pane at that thread; the bell uses it).
Any page: `?theme=light|dark|graphit|nachtblau|sepia|kontrast|system`, `?paper=dark|white`.

## Command maps (for the editor agents)

File: `src/commands/maps.ts`. The full table with labels, kinds, state keys,
args and shortcuts is in `COMMANDS.md` (generated, a test keeps it current).

- `DOCS_COMMANDS`, `SHEETS_COMMANDS`, `SLIDES_COMMANDS`: each includes
  `SHARED_COMMANDS` (undo/redo, clipboard, find/replace, bold/italic/underline,
  font family/size/color, link, comment, image, table, shape, zoom, view mode,
  follow user).
- `SHELL_COMMANDS`: handled by the shell (file.*, pane.*, ai.*, zoom in/out,
  focus search). Never sent to an editor.
- Kinds: `action` (`run(id)` or `run(id, args)`), `toggle` (`getState()[state]`
  is a boolean), `value` (`run(id, { value })`, `getState()[state]` holds the value).
- Ids are `namespace.name`, e.g. `format.bold`, `paragraph.align`,
  `cell.merge`, `number.format`, `slide.new`, `transition.set`.
- Editors call `preventDefault()` on keys they handle; the shell then leaves
  them alone. The shell never takes Ctrl+C/V/X/A, Tab or Ctrl+Enter.
- The shell also reads `canUndo`, `canRedo`, `zoom`, `viewMode`, and the
  comment anchors `selectionText` (docs), `selection` (sheets), `slide` (slides).

## Integration (`src/integration/`)

The only folder that imports `@office/*` (path aliases in `vite.config.ts`,
`vitest.config.ts`, `tsconfig.app.json`; `resolve.dedupe` keeps one copy of
`yjs`, `y-protocols`, `lib0`, `react`, `react-dom`, `lucide-react`, `radix-ui`).

| File | Does |
|---|---|
| `sync.ts` | `createDocument` / `openDocument` against the server, status, versions (list, preview, restore, create, name), password links (set, unlock, remove), copy into a new document. Version names and the document's `app` + `title` live in the encrypted Y.Doc (`officeVersions`, `officeMeta`) |
| `crypto.ts` | Share link fragments (`#k=…&s=…` edit, `#k=…&v=…` view, `#p=1&w=…` password, each with `&a=<app>`), fingerprint of the verify key |
| `adapter.ts` | `wrapApi(pkgApi, spec)`: shell command id → package command (or a reason such as "Folgt"), mapped and cached `getState`, status, formats |
| `docs.tsx`, `sheets.tsx`, `slides.tsx` | The real editors (lazy chunks) and their command tables; comments (Docs: its own threads; Sheets/Slides: `officeComments` anchored to a cell / slide); follow mode |
| `ai.tsx` | The `@office/ai` pane with `useAgentChat`, provider from the settings (Chuk account with token getter, OpenAI- or Anthropic-compatible, scripted test model in dev/e2e), change review hooks: undo of one AI run (`createAiUndoTracker`), accept/reject of Docs suggestions |
| `templates.ts` | Writes template content into the empty Y.Doc before the editor mounts (Docs: HTML import; Sheets: workbook data with sum formulas; Slides: layouts with text) |
| `editors.ts` | `React.lazy` registry: each editor and its WASM load on first use |
| `auth.ts` | Access token of the Chuk account (bridge command `setAccessToken`), memory only |

Opening a document: local copy first (IndexedDB), then the server. A
document seen for the first time on a device waits for the server copy
before the editor mounts (so no editor seeds a second empty document). A
template is written once by the creator. Since round 4 every ribbon,
backstage and context-menu command reaches its package (the packages take the
app ids; the adapters pass them through or ask for the value first with the
shell's choice/text/form dialogs, `components/shell/Ask.tsx`). Disabled with
their reason as tooltip are only: Docs `layout.bringForward`, `layout.group`
(Docs has no overlapping objects) and Sheets `review.spelling` (no German
dictionary in the package). Editor props from the shell: `blobs` (the
encrypted blob store, `blobStore(opened)`), `mode` (`edit`, `comment` for
commenter links and members, `view`), Docs `searchDocuments` (document chips
from the local index) and `onOpenLink`. Sheets and Slides comments are the
packages' own (`api.comments`); old `officeComments` threads move in once per
document (`comments.migrate`, writers only). Sheets prints its own pages
(print area, titles, orientation: `run('file.print')`, e2e through
`exportFile('html')`).

Local index: `stores/documents.ts` keeps title, type, owner, links, folder,
star, trash and the key set per document in IndexedDB (`chuk-office`:
`documents`, `folders`, `imports`), this browser only. The old placeholder
demo files are removed on load. Imported files wait in `imports` until the
editor calls `importFile`. Requests to the sync side:
`office/INTEGRATION_REQUESTS.md`.

## Bridge protocol (Flutter WebView)

`src/bridge/`. Version 1, plain JSON objects.

Transports (first match): `window.flutter_inappwebview.callHandler('chukOffice', msg)`,
a webview_flutter JavaScriptChannel `ChukOfficeHost.postMessage(json)`, or
`window.parent.postMessage(msg, '*')` in an iframe. Commands come in through
`window.chukOffice.receive(msgOrJson)` (for `evaluateJavascript`) or a
`message` event.

Web -> host events: `{ v: 1, type: 'event', name, data }`

| name | data |
|---|---|
| `ready` | `{ version: 1, app: 'chuk-office', route }` |
| `title` | `{ docId, title, app }` (on open and rename) |
| `dirty` | `{ docId, dirty }` (unsynced local changes) |
| `shareRequested` | `{ docId, title, url? }` (user pressed Teilen) |
| `route` | `{ path, docId \| null }` |
| `theme` | `{ theme, dark }` |
| `documentKeys` | `{ docId, app, title, keys: { docKey, signKey?, verifyKey } }`: every document in the local index, once, and again when its title or keys change (made, imported, opened). Host only; never logged |
| `saveFile` | `{ transferId, name, mime, size, index, count, data }`: an export for the host to save or share. `data` is base64 of one part (512 KB raw); parts share `transferId` |

Host -> web commands: `{ v: 1, type: 'command', id?, name, data }`; with an
`id` the web answers `{ v: 1, type: 'result', id, ok, error? }`.

| name | data |
|---|---|
| `openDocument` | `{ docId, app: 'docs'\|'sheets'\|'slides', title?, keys: { docKey, signKey?, verifyKey } }` |
| `setTheme` | `{ theme: <theme id> \| 'system', darkPaper? }` |
| `setUser` | `{ id, name, color? }` |
| `navigate` | `{ path }` (must start with `/`) |
| `setAccessToken` | `{ token: string \| null }` (Chuk account, for the AI; memory only) |
| `setConfig` | `{ syncUrl?: 'ws(s)://…', assetBaseUrl?: 'http(s)://…/', features?: { [name]: boolean } }`, merged into the current config |
| `setChrome` | `{ hostTitleBar: boolean, hostBack: boolean }`: what the host draws around the page |
| `importFile` | `{ transferId, name, mime?, index, count, data }`: a file to open as a new document, base64 in parts; the page acts on the last part (max 25 MB) |
| `setAccount` | `{ userId, secret: string \| null, name? }`: the Chuk account for invites by account and the account index. `secret` = base64 or base64url of 32 to 1024 bytes, the same on every device of the account (e.g. HKDF of the chuk_chat user key); `null` = signed out. Goes to `configureAccount` (`integration/sync.ts`), memory only. The access token comes separately (`setAccessToken`) |
| `setContacts` | `{ contacts: { id, name, email?, color?, publicKey? }[] }` (max 5000): people for the share dialog; `id` = Chuk account id. Replaces the host's list (`stores/contacts.ts`) |

Commands arrive through `window.chukOffice.receive` or a `message` event. A
`message` event counts only from the page's own window (the host's
`postMessage` into the page) or, inside an iframe, from the parent; a page
that opened this one, a popup or a child frame cannot set the account, the
config or the token.

Where the new messages land in the page (`src/bridge/host.ts`, installed by
`bridge()`):

- `setConfig`: kept in `hostConfig` (a store, `src/bridge/host.ts`), then the
  merged config goes to the registry `window.__officeConfig.apply(config)` that
  `src/integration/config.ts` installs at start (`main.tsx`): `syncUrl` ->
  `setSyncConfig` (open documents reconnect to the new server, documents made
  offline register there), `assetBaseUrl` -> the WASM loader. Only changed
  values are applied; a non-ws(s) `syncUrl` answers `ok: false`. Without a
  registry (bridge tests) the page sets `window.__chukOfficeServer` and the
  module base itself. Older notes for the same message:
  `syncUrl` goes to `window.__chukOfficeServer` (read at call time by
  `src/integration/sync.ts`), `assetBaseUrl` to the WASM loader. Then the
  whole merged config goes to **`window.__officeConfig.apply(config)`** when
  something registered it: that is the hook for the sync side (reconnect to a
  new server, feature switches). A registry that comes later finds the last
  config in `window.__chukOfficeHostConfig`. An exception in `apply` is
  answered as `ok: false`.
- `setChrome`: kept in `hostChrome` and set on `<html>` as
  `data-host-title-bar` / `data-host-back` (`"true"`/`"false"`). The Flutter
  app hides its own header in an editor and sends `hostTitleBar: false`, so
  the page keeps its title bar; on other pages it shows its header with Back
  and sends `true` (the page may then leave out a duplicate title or back
  chip, e.g. `html[data-host-back="true"] …`).
- `importFile`: the same path as "Importieren" on the start page
  (`routeImport` + `importFile` in `stores/documents.ts`), then `navigate` to
  `/d/<id>`. Unknown kinds answer `ok: false` ("Format nicht unterstützt").
  Kinds: docx, odt, md, txt, html, xlsx, ods, csv, pptx (no odp yet).
- `saveFile`: with a host, a click on an `<a download>` with a `blob:` or
  `data:` link (Backstage `downloadBlob`, any other) does not download in the
  WebView; the file goes to the host. Object URLs are read from a map kept by
  a wrapped `URL.createObjectURL`, so no `fetch` of a `blob:` URL is needed.
- `documentKeys`: from `indexStore` (only with a host).

Heavy WASM on demand (`src/bridge/modules.ts`): the app build leaves pandoc
(odt, 60 MB) and the Typst compiler (PDF, 27 MB) out and writes
`office-modules.json` (file, size, sha256). `bridge()` wraps `window.fetch`:
a fetch of a listed `/assets/*.wasm` comes from Cache Storage
(`chuk-office-modules-v1`) or once from `assetBaseUrl` (default
`https://office.chuk.chat/assets/`, needs CORS), is checked against its
SHA-256 and kept. The page shows "Für diesen Export wird einmalig ein Modul
geladen (x MB)" with a percentage; offline it says so and the export fails
with a clear message. Without a manifest (the web site) nothing changes.

Keys travel only through `openDocument`, never in a URL. For WebView use,
serve the build over a local HTTP origin (share links use the `#k=` fragment,
so the router is a browser router, not a hash router).

## Themes

`src/themes/themes.ts`, shadcn token names. Default: follow the system
(dark, and high contrast when the OS asks for more contrast).

| id | Name | Notes |
|---|---|---|
| `light` | Hell | mockup tokens; muted text #6b6b74 (AA on muted surfaces) |
| `dark` | Dunkel | exact mockup tokens, page stays white |
| `graphit` | Graphit | near black for OLED |
| `nachtblau` | Nacht-Blau | deep blue-grey dark |
| `sepia` | Sepia | warm light paper |
| `kontrast` | Hoher Kontrast | black on white, strong borders, AAA text |

"Dunkles Papier" (dark themes only) turns the page dark too. Chooser in the
title bar and on the settings page; stored in localStorage. Tests check every
token, the exact light/dark values and WCAG contrast for each theme.

## Layouts

- Desktop (>= 1200 px): full ribbon, panes inline (360 px).
- Tablet (700 to 1199 px): ribbon tabs plus a one-row simplified toolbar like
  Office on iPad, panes open as a sheet from the right, search behind an icon.
- Phone (< 700 px): compact title bar with a menu, the document fitted to the
  width, a bottom edit toolbar and an "Alle Werkzeuge" sheet; panes as bottom sheets.

## Bundle sizes

Measured with `npm run build && npm run size` (2026-12-23). Only "Start"
loads with the page; each editor, the AI pane and every WASM file load when
first needed.

| Teil | Dateien | Größe | gzip |
|---|---|---|---|
| Start (Startseite, Shell, Sync, Krypto) | 7 | 1.0 MB | 322 KB |
| Dokument-Editor (TipTap, docx, Markdown) | 7 | 680 KB | 215 KB |
| Tabellen-Editor (Grid, ExcelJS, Diagramme) | 8 | 496 KB | 155 KB |
| Präsentations-Editor (Quill, pptx) | 6 | 1.3 MB | 414 KB |
| KI-Bereich (@office/ai) | 1 | 90 KB | 29 KB |
| IronCalc WASM (erste Tabelle) | 1 | 2.0 MB | 708 KB |
| Rechen-Worker (erste Tabelle) | 1 | 214 KB | 55 KB |
| Typst WASM (erster PDF-Export eines Dokuments) | 1 | 27.0 MB | 10.3 MB |
| pandoc WASM (erster odt-Import/-Export) | 1 | 59.6 MB | 16.3 MB |

"Editor" rows are what opening the first document of that type adds (its
chunk plus the shared code the start page does not have yet). Exports and
imports load their libraries on first use as well (ExcelJS, SheetJS, docx,
mammoth, pptxgenjs), not counted above.

## Performance (2026-12-23)

`e2e/r3-perf.spec.ts` (e2e build, headless system Chrome, local server, one
worker; numbers in `_scratch/office/app/round3/perf.json`). The machine was
shared with other builds, so take them as orders of magnitude; a run with
three busy workers was about 3 to 5 times slower.

| What | Result |
|---|---|
| Start page, cold context: DOMContentLoaded / first paint = interactive (no long task after) | 220 ms / 368 ms, 2 long tasks during load, 391 KB JS transferred (gzip) |
| Start page: template gallery visible after `goto` | 397 ms |
| Open from the list, first / second time: Docs | 350 / 256 ms |
| Sheets (IronCalc WASM on first open) | 416 / 321 ms |
| Slides | 900 / 1814 ms (thumbnails render; the second open varied most) |
| Pane toggles (7 opens, switches, closes in Docs) | 7 long tasks, longest 96 ms; frame p95 83 ms, the same as idle in headless Chrome (no GPU, ~12 fps rAF) |
| Pane layout | the page keeps its width (794 px) when a pane opens; it moves left (323 to 143 px) to make room, no reflow of the text |
| Version authors | per version from `versionAuthors` (signed entries), first 20 versions in parallel |

## Shell features (round 3)

- **Share dialog**: invite by account with a contact search (`integration/sharing.ts`
  sources: host app contacts through the bridge command `setContacts`, Einstellungen >
  Kontakte, people of shared documents), roles Lesen / Kommentieren / Bearbeiten,
  member list with a safety number per person (60 digits like Signal, the same on
  both sides: the two account fingerprints when both are known, else the document
  key), link expiry with a date picker, revoke one link. Wired to the protocol 3
  functions of `integration/sync.ts` (looked up by name in `sharing.ts`, so a rename
  only turns a feature off): `createShareLink` (every link has a server record:
  role incl. comment, expiry enforced by the server, password), `revokeShareLink`
  (one link alone, nothing else changes), `inviteAccount` + `hasAccount` +
  `ownFingerprint` (invite by account, needs the host's account secret and the open
  document), `shareReadiness` (a document made offline shows why it cannot be shared
  yet). Without them (older server, no account): invites are "Vorgemerkt" (no key
  leaves the device), a password link expires through the owner's client (slot
  deleted on the next open after the date), an older key link without a record is
  revoked by new keys plus new addresses for the other key links. e2e builds take a
  test backend on `window.__chukOfficeSharing` for member functions.
- **Comments pane** (all three apps): filters Offen / Meine / Erwähnungen / Erledigt /
  Alle, @mentions with suggestions (people in the document, members, owner), jump to
  the commented place. Docs uses its own comment model; Sheets and Slides use theirs
  as soon as the package exports `listComments` and reports `state.comments` (same
  shape and commands as Docs), older shell threads (`officeComments`) stay readable.
- **Bell** (`stores/notifications.ts`): mentions, replies in my threads, new comments in
  my documents, documents shared with me. Derived on this device from the decrypted
  threads of open documents; stored per person in localStorage; a click opens the
  document at the thread (`?thread=`).
- **Version history**: "Aktuelle Version" (the live state) on top, author avatars per
  version (`authors` from the sync adapter when it sends them), named versions and the
  filter "Nur benannte", compare two versions (or one with the live state): Docs word
  diff, Sheets changed cells framed, Slides changed elements outlined before/after;
  restore from the comparison; "Kopie daraus erstellen".
- **Home**: folder tree with subfolders (drag documents and folders onto folders),
  Zuletzt geöffnet, Für mich freigegeben, Mit Stern, Vorlagen, Papierkorb; sort by
  name, owner, change, opening, creation; selection (Strg/Umschalt + click, checkboxes)
  with bulk star, move, trash, restore, delete; offline mark per document (from the
  `office-sync` IndexedDB `meta` rows: offline verfügbar / noch nicht synchronisiert /
  nicht auf diesem Gerät); storage of the account (sync adapter `accountUsage`) or of
  this browser; 31 templates in 5 categories.
- **Command search**: the title bar search lists commands under "Im Dokument suchen";
  Alt+Q opens the palette (">" = commands only). Every ribbon command of the app,
  options (alignment, styles, fonts) and the shell commands; the few the packages do
  not have stay listed, disabled. German and English names both match.
- **Print** (Strg+P, Datei > Drucken): Docs and Slides print their PDF export (pages,
  one slide per page) from a hidden frame; Sheets prints the package's print pages
  (print area, print titles, orientation, margins of the sheet's print setup). A
  browser that cannot print a PDF from a frame downloads it.
- **i18n**: every shell string is in `src/lib/i18n/de.ts` / `en.ts` (a test checks keys
  and placeholders); command, ribbon, tab and group labels stay German in the maps and
  are translated through `ribbon.en.ts` (a test checks every label).

## Render checks (dev and e2e builds)

`src/lib/renderCount.ts`: `countRender(name)` in EditorShell, TitleBar, Ribbon,
StatusBar, CommentsPane and the command results adds to
`window.__chukOfficeRenders`. `e2e/r4-idle.spec.ts` connects two people and
expects zero renders of the shell while nobody types. `wrapApi` keeps the same
state snapshot while the package notifies without a change (awareness ticks,
caret moves); the status bar values are part of the snapshot (`__status`).

## Limits

- Not wired because the package does not do it: Docs "Ebene nach vorne" and
  "Gruppieren" (no overlapping objects), Sheets "Rechtschreibung".
- Inviting by account needs the host to send `setAccount` (account secret) and
  contacts with Chuk account ids; without them people are "Vorgemerkt". Member roles
  after an invite change only in the local list (no server function for it yet).
- The expiry date of a link with a server record is fixed when it is made (no
  function to change it).
- Notifications are local: a mention reaches a person when they open the document
  (no push yet; a content-free push needs the server).
- Text inside the editor packages (their own toolbars, dialogs, cards) is the
  packages' own and German.
- QA list: `QA.md`.

## Dependencies (licenses)

From the mockup: react, react-dom, radix-ui, class-variance-authority, clsx,
tailwind-merge, tailwindcss, @tailwindcss/vite, tw-animate-css, lucide-react
(ISC), @fontsource-variable/geist and geist-mono (OFL-1.1, fonts), vite,
typescript, oxlint, @vitejs/plugin-react (all MIT unless noted).

New in the app: react-router (MIT), yjs (MIT), y-protocols (MIT),
sonner (MIT); dev: vitest (MIT), jsdom (MIT), fake-indexeddb (Apache-2.0),
@playwright/test (Apache-2.0). Through the packages (their READMEs list the
licenses): TipTap, mammoth, docx, typst.ts, pandoc-wasm (GPL, separate WASM
loaded on first odt use), IronCalc, ExcelJS, SheetJS CE, chart.js, Quill,
pptxgenjs, pptxtojson, hash-wasm, @noble/curves.
