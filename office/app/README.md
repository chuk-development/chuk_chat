# @office/app: the Chuk Office shell

The product shell of Chuk Office (Plane CHAT-407): home page with the file
list, the editor frame (title bar, ribbon, panes, status bar), share dialog,
version history, themes, settings and the bridge to the Flutter app. The
editors, sync, crypto and AI come from the packages under `office/packages/`.
Until those exist, `src/integration/` holds one placeholder adapter per
package (see "Integration"). Look: `office/mockup/DESIGN.md`; this app reuses
the tokens, shadcn components and office components of `office/mockup/web`.

## Commands

```bash
npm install
npm run dev          # http://localhost:5180 (Vite)
npm run build        # tsc -b + vite build -> dist/
npm test             # Vitest (unit: stores, command maps, themes, bridge, adapters)
npm run test:e2e     # Playwright, headless system Chrome (channel "chrome"); builds
                     # dist-e2e in mode "e2e" and serves it on :5190
npm run shots        # only the screenshot spec -> _scratch/office/app/*.png
npm run lint         # oxlint
UPDATE=1 npx vitest run src/commands/markdown.test.ts   # regenerate COMMANDS.md
node scripts/look.mjs <outDir> name=/path[@WxH] ...     # quick shots of a running dev server
```

Test hooks (`window.__chukOffice.commandLog`, `shellCommands`) exist only in
the dev server and in `--mode e2e` builds, never in `npm run build`.

## Structure

```
src/
  main.tsx, App.tsx          start, routes, bridge wiring, ?theme= deep link
  pages/                     HomePage, EditorPage (the frame), SettingsPage, NewDocPage
  components/
    ui/                      shadcn (new-york, neutral) + sonner toaster
    shell/                   TitleBar, RibbonTabs, ribbon/ (renderer, primitives),
                             StatusBar, Backstage (Datei), ShareDialog, ThemeMenu,
                             EditorContextMenu, panes/ (History, Comments, Info, header)
    home/                    Sidebar, TemplateGallery, DocViews (list, grid, menus), dialogs
    preview/                 template/page/sheet/slide renderings (thumbnails, placeholders)
  commands/
    maps.ts                  THE COMMAND MAPS (one per app + shared + shell)
    ribbon.ts                ribbon layout per app and tab, phone toolbar
    shortcuts.ts             shortcut parsing and matching (from the maps)
    markdown.ts              renders COMMANDS.md
  integration/               the ONLY place that will import @office/* packages
    types.ts                 contract types (copy of ARCHITECTURE.md)
    crypto.ts  sync.ts  docs.tsx  sheets.tsx  slides.tsx  ai.tsx
    editors.ts               app id -> editor adapter
    comments.ts              comment threads in the Y.Doc (map "comments")
    placeholders/            mockup canvases, placeholder EditorApi, AI pane
  stores/                    settings (localStorage), documents (IndexedDB index), demo data
  themes/themes.ts           all theme token sets, applyTheme, contrast
  bridge/                    Flutter host bridge (protocol.ts, bridge.ts)
  lib/                       apps (types, import routing), templates, i18n, store helper
e2e/                         Playwright specs
COMMANDS.md                  generated table of every command id (for the editor agents)
```

## Routes

| Route | Page |
|---|---|
| `/` | Start: new from blank or template, recent files |
| `/shared`, `/starred`, `/trash`, `/folder/:id` | file views |
| `/new/:app?template=<id>&folder=<id>` | creates a document and opens it |
| `/d/:docId` | editor frame; `#k=<key>` opens a share link not yet in the index |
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

## Adapter contract (`src/integration/`)

Every adapter follows `office/ARCHITECTURE.md`. Only these files may import
`@office/*`. Today each is a placeholder.

| File | Package | Placeholder today | Integration |
|---|---|---|---|
| `crypto.ts` | `@office/crypto` | random keys, share link encode/parse (`#k=`, `#pw`), fingerprint via SHA-256 | call the package for keys, Argon2id wrap, link codec, recipient wrap |
| `sync.ts` | `@office/sync` | in-memory `Y.Doc` per id, simulated status, in-memory versions, demo peers in awareness | forward `createDocument`/`openDocument`; drop `demoPeers`/`seedVersions`; set `PLACEHOLDER = false` |
| `docs.tsx`, `sheets.tsx`, `slides.tsx` | editors | mockup canvas + placeholder `EditorApi` built from the command map | `export const DocsEditor = (p) => <Real {...p} />` (extra props `template`, `title`, `importInfo` may be ignored) |
| `ai.tsx` | `@office/ai` | mockup AI pane, demo chat for the sample files | render the package pane with the same `AiPaneProps` (model, base URL, key, `EditorApi.ai`) |
| `comments.ts` | (docs etc.) | threads in `doc.getMap('comments')` | keep, or map to the editor's comment API |

Steps when a package lands: uncomment its alias in `vite.config.ts`
(`@office/x` -> `../packages/x/src`), replace the adapter body, delete the
copied types from `types.ts`, run `npm test && npm run test:e2e`.
`resolve.dedupe` already covers `yjs`, `y-protocols`, `y-prosemirror`,
`react`, `react-dom`.

Contract proposals that came up in the shell (not in ARCHITECTURE.md yet):
`versions.rename(id, label)` (naming an existing version; the placeholder has
`nameVersion`), and a comments API if the editors keep comments elsewhere.

Local index: `stores/documents.ts` keeps title, type, owner, members, links,
folder, star, trash and the local key set per document in IndexedDB
(`chuk-office`: `documents`, `folders`, `imports`). Imported files wait in
`imports` until the editor calls `importFile`. The encrypted index sync comes
with `@office/sync`. Demo files are seeded once while `PLACEHOLDER` is true.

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

## Limits

- Everything behind the adapters is a placeholder: no real editing, no
  server, no real encryption, AI answers with a "not connected" note.
- Export works for md, txt, html and csv only (placeholder); docx/xlsx/pptx/
  odt/ods/odp/pdf/png show "folgt" until the editor packages export them.
- "Vergleichen" (compare versions) is disabled.
- Command labels are German only; the UI strings have an English map
  (`src/lib/i18n.ts`).

## Dependencies (licenses)

From the mockup: react, react-dom, radix-ui, class-variance-authority, clsx,
tailwind-merge, tailwindcss, @tailwindcss/vite, tw-animate-css, lucide-react
(ISC), @fontsource-variable/geist and geist-mono (OFL-1.1, fonts), vite,
typescript, oxlint, @vitejs/plugin-react (all MIT unless noted).

New in the app: react-router (MIT), yjs (MIT), y-protocols (MIT),
sonner (MIT); dev: vitest (MIT), jsdom (MIT), fake-indexeddb (Apache-2.0),
@playwright/test (Apache-2.0).
