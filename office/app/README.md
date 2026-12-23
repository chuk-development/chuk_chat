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
                             (input dialogs for commands), EditorContextMenu,
                             panes/ (History, Comments, Info, header)
    home/                    Sidebar, TemplateGallery, DocViews (list, grid, menus), dialogs
    preview/                 template/page/sheet/slide renderings (thumbnails, placeholders)
  commands/
    maps.ts                  THE COMMAND MAPS (one per app + shared + shell)
    ribbon.ts                ribbon layout per app and tab, phone toolbar
    shortcuts.ts             shortcut parsing and matching (from the maps)
    markdown.ts              renders COMMANDS.md
  integration/               the ONLY place that imports @office/* packages (see "Integration")
    types.ts                 contract types + AppEditorApi (the shell's view of an editor)
    adapter.ts               wrapApi: shell command ids -> package commands, state, "Folgt"
    crypto.ts  sync.ts  docs.tsx  sheets.tsx  slides.tsx  ai.tsx  templates.ts  auth.ts
    editors.ts               app id -> lazy editor adapter
    comments.ts              CommentsApi; shell threads for Sheets/Slides (map "officeComments")
    follow.ts                follow mode helper
  stores/                    settings (localStorage), documents (IndexedDB index)
  themes/themes.ts           all theme token sets, applyTheme, contrast
  bridge/                    Flutter host bridge (protocol.ts, bridge.ts)
  lib/                       apps (types, import routing), templates, i18n, store helper
e2e/                         Playwright specs (real server: global-setup.ts; collab, ribbon,
                             export, home, settings, a11y, shots)
QA.md                        bugs found and fixed, what is left
COMMANDS.md                  generated table of every command id (for the editor agents)
```

## Routes

| Route | Page |
|---|---|
| `/` | Start: new from blank or template, recent files |
| `/shared`, `/starred`, `/trash`, `/folder/:id` | file views |
| `/new/:app?template=<id>&folder=<id>` | creates a document and opens it |
| `/d/:docId` | editor frame; a share link fragment (`#k=…`, `#p=1…`) adds the document to the index (password page for `#p=1`), then the fragment is removed from the address bar |
| `/settings` | theme, language, profile, default font, AI, shortcuts |

Editor deep links (screenshots, host app): `?pane=ai|comments|history|info|none`,
`?tab=<ribbon tab>`, `?backstage=info|new|open|export|...`, `?dialog=share`.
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
template is written once by the creator. Ribbon buttons whose command the
package does not have yet are disabled with a tooltip "…: Folgt" (counts:
Docs 72 real / 32 Folgt, Sheets 45 / 43, Slides 60 / 20; `e2e/ribbon.spec.ts`).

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

Host -> web commands: `{ v: 1, type: 'command', id?, name, data }`; with an
`id` the web answers `{ v: 1, type: 'result', id, ok, error? }`.

| name | data |
|---|---|
| `openDocument` | `{ docId, app: 'docs'\|'sheets'\|'slides', title?, keys: { docKey, signKey?, verifyKey } }` |
| `setTheme` | `{ theme: <theme id> \| 'system', darkPaper? }` |
| `setUser` | `{ id, name, color? }` |
| `navigate` | `{ path }` (must start with `/`) |
| `setAccessToken` | `{ token: string \| null }` (Chuk account, for the AI; memory only) |

Keys travel only through `openDocument`, never in a URL. For WebView use,
serve the build over a local HTTP origin (share links use the `#k=` fragment,
so the router is a browser router, not a hash router).

## Themes

`src/themes/themes.ts`, shadcn token names. Default: follow the system
(dark, and high contrast when the OS asks for more contrast).

| id | Name | Notes |
|---|---|---|
| `light` | Hell | exact mockup tokens |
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

## Limits

- Commands marked "Folgt" (page setup, design tab, many formula tools, some
  slide animations) are not in the packages yet. Sheets has no zoom.
- "Personen einladen" (sharing with an account) waits for the account index;
  links (edit, view, password) work. "Alle Links widerrufen" rotates the keys.
- Commenter links are not possible yet (writing a comment needs the sign key).
- Link expiry is not offered (the server has no expiry).
- "Vergleichen" (compare versions) is disabled.
- Comments of Sheets and Slides are anchored to a cell reference / slide
  number, not to a moving range.
- Command labels are German only; the UI strings have an English map
  (`src/lib/i18n.ts`).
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
