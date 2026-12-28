# Chuk Office in the app

Status: 2026-12-23, round 2 (Plane epic CHAT-407): bridge messages for keys,
config, chrome, import and export; heavy WASM on demand; "In Office öffnen"
in the chat. Chuk Office (Docs,
Sheets, Slides) is one TypeScript app in `office/app`
(`office/ARCHITECTURE.md`). The Flutter app shows the same web bundle in a
WebView. This file is the contract of the Flutter side. The web side of the
bridge is `office/app/src/bridge/` and the table in `office/app/README.md`
("Bridge protocol").

## 1. Turn it on

Build flag `FEATURE_OFFICE` (default `false`, `lib/app/config/platform_config.dart`).
It is not in the `run.sh` defaults. With the flag on, both sidebars show the
entry "Dokumente" (English UI: "Documents"), from `buildSidebarNavigationCards`
in `lib/features/chat/sidebar/sidebar_common.dart`.

```bash
scripts/build_office_bundle.sh               # office/app -> assets/office/
flutter run -d linux $(PRINT_DEFINES=1 ./run.sh linux) \
  --dart-define=FEATURE_OFFICE=true          # run.sh does not pass this flag
```

`run.sh` and `run-hot.sh` pass only their own list of flags
(`ALL_FEATURE_FLAGS`), so add the define by hand. Release builds: add
`--dart-define=FEATURE_OFFICE=true` after running the script.

**CI and release jobs that turn the flag on must run
`scripts/build_office_bundle.sh` before `flutter build`.** `assets/office/` is
build output and gitignored (only its two README files are tracked, so the
asset folders in `pubspec.yaml` always exist). A build without the bundle
still works; the screen then says "Diese App wurde ohne Office gebaut."

The script runs `npm ci` in `office/app` only when `node_modules` is missing
or older than `package-lock.json` (`--install` / `--no-install` force it),
then `vite build --base /` into a temp folder, leaves the two heavy WASM
files out (section 7), and swaps the result into `assets/office/`.
`--app DIR` builds another copy of `office/app` (with its `../packages`),
e.g. a `git archive` snapshot while `office/app` is in the middle of a change
by another agent. A failed build leaves the old bundle in place. It refuses a
bundle with files deeper than `assets/<file>`: Flutter asset folders are not
recursive, so a new subfolder must be added to `pubspec.yaml` first.

**Base `/`, not `./`.** The web app uses a browser router whose `basename`
comes from the Vite base. With `./` the basename is `.`, no route matches and
the page stays blank (checked 2026-12-23). The app serves the bundle at the
origin root, so `/` is right.

Sync server: `OFFICE_SYNC_URL` (default `wss://office.chuk.chat`, not
deployed yet), a `--dart-define` (`lib/features/office/office_config.dart`).
The app sends it to the page at run time (`setConfig`), so one bundle serves
every build; the script still bakes it in as `VITE_OFFICE_SERVER` for the
web site. The app also needs it for the page's CSP (a plain `ws://` server is
added there). `OFFICE_ASSET_BASE_URL` (default
`https://office.chuk.chat/assets/`) is where the page loads the heavy WASM
modules (section 7); an `http://` value (local tests) is added to the CSP.

## 2. How the bundle loads

`OfficeBundleServer` (`lib/features/office/server/office_bundle_server.dart`)
serves `assets/office/` over `http://127.0.0.1:<port>/` on every native
platform. The files come from the app bundle, so no network is needed.

| Platform | WebView | Page -> app |
|---|---|---|
| Android, iOS, macOS, Windows | `flutter_inappwebview` | `window.flutter_inappwebview.callHandler('chukOffice', msg)` |
| Linux | WebKitGTK, `webview_all_linux` (the artifacts path, `LinuxPreviewSurface`) | JavaScript channel `ChukOfficeHost.postMessage(json)` |
| Web build | none | the screen shows a note; Office is its own site there |

App -> page: `window.chukOffice.receive(<json string>)` through
`evaluateJavascript` / `runJavaScriptReturningResult`. The JSON goes in as one
string literal (`OfficeCommand.toReceiveScript`). A command is only sent while
the WebView shows a URL of the bundle server.

Why a loopback server and not `file://` or a custom scheme: the browser
router needs every path to give `index.html` (the server falls back to it for
paths without an extension; a missing `x.js` stays a 404), WASM needs
`application/wasm` (the server sets the content type from its own table,
`kOfficeMimeTypes`), and IndexedDB and module workers need a real origin.

Rules of the server: binds `127.0.0.1` only; the `Host` header must be
`127.0.0.1:<port>` (no DNS rebinding); `GET`/`HEAD` only; only files of the
bundle list, by exact path; unknown file kinds are not served. `index.html`
gets a CSP: scripts only from the bundle plus `'wasm-unsafe-eval'` and
`'unsafe-eval'` (the Typst compiler's wasm-bindgen glue calls
`new Function(...)` with fixed strings from the WASM, its default
access-model and registry callbacks; without it every PDF export failed,
seen 2026-12-23; dropping it needs a change in `packages/docs`, see
`office/INTEGRATION_REQUESTS.md` item 10), frames only from the bundle and
`blob:` (the print frame; no `data:` frames, SEC-20),
styles `'unsafe-inline'` (the theme tokens are inline), connections to the
bundle, `blob:`/`data:`, `https:`/`wss:` (sync server, module server, the AI
pane's model URL) and plain `ws:`/`http:` URLs of a local sync or module
server when set. The server holds no secret.

**Origin.** The server first tries port `47180` (`kOfficePreferredPort`), so
the origin, and with it the page's IndexedDB (offline copies, the web app's own
index), stays the same from one start to the next. When the port is taken (a
second instance), it takes a random port: that page starts with an empty
IndexedDB. Storage is persistent: `incognito: false` on `flutter_inappwebview`;
on Linux the WebKit profile `chuk-office`
(`<webkit data dir>/webview_all_profiles/chuk-office`).

Only pages of the bundle server may load in the view. Any other navigation is
cancelled and offered as a link (`offerExternalLink`, the artifact rule).

## 3. The screen and the bridge

`OfficeScreen` (`lib/features/office/screens/office_screen.dart`), opened
with `openOfficeScreen(context, document: ..., importFile: ...)` on the root
navigator. The logic is in `OfficeHostController`
(`lib/features/office/services/office_host_controller.dart`); the messages are
in `lib/features/office/bridge/office_bridge_protocol.dart`. The table of all
messages is in `office/app/README.md` ("Bridge protocol"); the web side is
`office/app/src/bridge/` (`host.ts` for the round 2 messages).

- On `ready` the app sends, in this order: `setConfig` (`syncUrl`,
  `assetBaseUrl`, `linkBase`), `setUser` (Supabase user id, the profile display name or
  "Ich", a colour from the id), `setTheme` (`light`, `dark`, or `kontrast` for
  high contrast; it follows the app theme), `setAccessToken`, `setChrome`,
  then `openDocument` when a document waits, then waiting imports. If `ready`
  went out before the app listened, a probe after the page load
  (`kOfficeProbeScript`) finds the bridge.
- `setAccessToken`: the Supabase access token for the page's AI provider
  "chuk", sent on ready and after every refresh, null when signed out. The
  page keeps it in memory only. The debug entry sends none.
- `setConfig`: the page sets its sync URL at run time and hands the merged
  config to `window.__officeConfig.apply(config)` when the sync side
  registered one: the hook for reconnecting to another server (README,
  "Bridge protocol").
- **One title bar.** In an editor (`route` `/d/...`) the page's own title bar
  shows title, rename, save state and Teilen, so the app hides its header and
  sends `setChrome { hostTitleBar: false, hostBack: false }`. On every other
  page the app shows its header ("Dokumente", Back) and sends `true`. The
  scaffold keeps one widget tree for both states, so the WebView is never
  rebuilt (that would reload the page). The old cloud mark for `dirty` went
  with the header; the page shows its save state itself.
- **Desktop window title:** "<document title> - Chuk Office", "Chuk Office" on
  the other pages; on close the title of the chat in view comes back
  (`WindowTitleService.compose`).
- `route`: the page's path; it decides Back. Back (header chip, Android back)
  runs `history.back()` in the page on any page except `/`; on `/` it closes
  the screen.
- `shareRequested`: the link gets the public origin first
  (`officePublicLink`, SEC-02: a link to `http://127.0.0.1:47180` would hand
  the keys to whatever program holds that port on the recipient's device;
  `linkBase`, define `OFFICE_LINK_BASE`, default `https://office.chuk.chat`,
  also goes to the page in `setConfig`). Android, iOS and macOS open the
  system share sheet with the link; Linux and Windows copy it and say "Link kopiert". Without a link
  the app says to create one in the share dialog first.
- `saveFile` (exports): the parts are put together (max 200 MB; size, name
  and count must match) and saved with `FileSaveService` (the system save
  dialog, or the download folder the user set; Android SAF). Notice
  "Gespeichert". The name comes from a title any editor can set, so the
  host keeps only a plain base name (`safeFileName` in
  `lib/core/files/file_save_service.dart`, SEC-10: no path, no leading dots,
  no control or reserved characters, 120 characters at most), in the
  controller and again in `FileSaveService.save`.
- `importFile`: the app sends the file in 512 KB parts, one after the other;
  the last part carries an id and the page answers when the document is made.
  A refusal shows "Die Datei konnte nicht in Office geöffnet werden."
- `documentKeys`: goes into the sealed index
  (`OfficeDocumentIndex.rememberKeys`, keeps the time it was last opened).
- **Notices on Linux.** WebKitGTK is drawn above Flutter, so a snackbar would
  be hidden. On Linux notices show in a bar above the view
  (`OfficeNoticeBar`; the view is 44 px shorter for 4 s); elsewhere they are
  the app's snackbar.

## 4. Keys

Document keys go to the page only inside `openDocument`, never in a URL. They
are never logged: every `toString` of the bridge and index types is redacted,
and the share link (key in `#k=`) is never logged or stored.

The app's list of documents it can open (`OfficeDocumentIndex`,
`lib/features/office/storage/office_document_index.dart`) holds id, editor,
title and keys. At rest it is one blob sealed with the user's chat key
(`EncryptionService.encrypt`, AES-256-GCM) in the SQLite `kv_cache`, key
`office_index_v1_<user id>`. Never SharedPreferences: without an unlocked chat
key, signed out, or on the web, the list stays in memory only. A blob that
does not open (another key) is ignored, not deleted.

Keys are merged, never just replaced (SEC-03, `mergeOfficeKeys`): the same
document key and verify key only ever gain a sign key; a weaker set with
other keys (a view link, an `openDocument` from somewhere else) is dropped;
a set as strong or stronger with other keys (a rotation) is taken and the
old set stays in `previousKeys` (never sent to the page). `openDocument`
sends the merged set. One index per user for the whole app
(`OfficeDocumentIndex.forUser`), so the screen and the chat panel do not
write over each other.

The page itself keeps the same keys and the document content in clear in
the WebView profile (IndexedDB); only the host's copy is sealed (SEC-19, as
the project rule "no local encryption" wants).

Documents made or imported in the page reach the index through
`documentKeys` (every document of the page's index once per start, then each
change), so their keys are backed up in the sealed index and survive a new
origin. A document deleted in the page stays in the app index.

## 5. Run it

Tests: `flutter test test/features/office` (protocol, server, index,
controller, screen with a fake page, sidebar entry with the flag off and on).

Headless check without sign-in: the debug entry
`lib/features/office/debug/office_debug_main.dart` opens only the Office
screen with a local test user and an in-memory index (no account, no key; it
refuses to start in release mode).

```bash
scripts/build_office_bundle.sh
flutter build linux --debug -t lib/features/office/debug/office_debug_main.dart
Xvfb :91 -screen 0 1440x900x24 &
env -u WAYLAND_DISPLAY DISPLAY=:91 GDK_BACKEND=x11 HOME=$PWD/_scratch/office/flutter/home \
  build/linux/x64/debug/bundle/chuk_chat
import -display :91 -window root _scratch/office/flutter/shot.png
```

The separate `HOME` keeps the WebKit data and the app data away from the
owner's. Never run the full app against the owner's data for a test.

More defines of the debug entry: `OFFICE_DEBUG_IMPORT=<file>` opens that
file through `importFile` at start; `OFFICE_DEBUG_SAVE_DIR=<dir>` writes
exports there instead of the save dialog. For the module loader, serve
`build/office-modules/` with `Access-Control-Allow-Origin: *` (plain
`python3 -m http.server` sends no CORS) and pass
`--dart-define=OFFICE_ASSET_BASE_URL=http://127.0.0.1:<port>/`. The sync
server must speak the bundle's protocol: a snapshot bundle (`--app`) needs
the snapshot's `office/server`, else the page says "bad_proto".

## 6. Open a chat attachment in Office

With `FEATURE_OFFICE` a sent file card (`_SentDocumentCard` in
`lib/features/chat/messages/bubble/images.dart`) gets an "In Office öffnen"
button (`officeOpenAction`, `lib/features/office/widgets/office_open_action.dart`)
for docx, odt, md, xlsx, ods, csv and pptx (odp: the page cannot import it
yet). The tap opens Office and sends the file with `importFile`; the page
makes a new document and opens it. Flag off: no button, no copy kept.

The original bytes: the chat keeps only the Markdown of a sent document. The
smallest safe change: when a document finished its conversion
(`FileAttachmentHandler.handleUploadStatusUpdate`), the file is copied from
its local path into `<support>/office_originals/<sha256(name, markdown)>.bin`
(`OfficeOriginalCache`: up to 25 MB a file, 500 MB in all, oldest out
first). The card finds it again from the same name and Markdown, so the chat
payload does not change. Plaintext, like the image cache (CLAUDE.md, "Local
Cache Architecture"). A Markdown file is its own original. Only the device
that sent the file has the copy: a synced chat on another device, the web
build or a file from the AI show no button. Keeping originals in the
encrypted chat sync (like images) is the next step.

## 7. Bundle size

`scripts/build_office_bundle.sh` leaves pandoc (`pandoc-*.wasm`, 60 MB, odt)
and the Typst compiler (`typst_ts_web_compiler_bg-*.wasm`, 27 MB, PDF) out of
`assets/office/` (97 MB -> 9.8 MB) and moves them to `build/office-modules/`
(`--modules-out DIR`). `--with-heavy-wasm` (or
`OFFICE_INCLUDE_HEAVY_WASM=1`) keeps them in.

How: the packages load these files with a plain `fetch(<Vite URL>)`
(`packages/docs/src/convert/odt.ts`, `pdf.ts`; not changed). The script
writes `office-modules.json` (file, size, SHA-256) next to `index.html`. The
page bridge (`office/app/src/bridge/modules.ts`) wraps `window.fetch` and
answers a fetch of a listed WASM path from Cache Storage
(`chuk-office-modules-v1`), or once from the asset base URL (`setConfig
assetBaseUrl`, default `https://office.chuk.chat/assets/`) after a SHA-256
check. No service worker: it needs its own root file, registration and
update rules in every WebView; the fetch wrapper does the same in a few
lines. Without a manifest (the web site, `--with-heavy-wasm`) nothing
changes.

The page shows "Für diesen Export wird einmalig ein Modul geladen (x MB)"
with a percentage, then "Modul geladen". Offline: "Modul konnte nicht
geladen werden. Keine Internetverbindung." and the export fails with "Das
Modul für diesen Export braucht einmalig eine Internetverbindung."

**Deploy:** upload the files of `build/office-modules/` to
`https://office.chuk.chat/assets/` (hashed names, `Content-Type:
application/wasm`, `Access-Control-Allow-Origin: *`, long cache). Not
deployed yet: until then the first PDF or odt export in the app fails. Each
bundle build lists its own hashes; keep old files for older app versions.

APK size, release arm64 (`scripts/build_apk.sh --no-install`, 2026-12-23):

| Bundle | `assets/office/` | APK |
|---|---|---|
| `--with-heavy-wasm` | 97 MB | 76.2 MB |
| default (modules on demand) | 9.8 MB | 48.5 MB (-27.7 MB) |

## 8. Not done yet

- **The editor page does not register its editor for the chat's AI yet**
  (`office/INTEGRATION_REQUESTS.md` item 10.1, a two-line change in
  `pages/EditorPage.tsx`). Until then every chat Office tool answers "the
  document did not open".
- **Share links in the page** still use `location.origin` for "Link
  kopieren" (item 10.2); the host rewrites only links it is handed.
- `flutter_inappwebview` 6.1.5 has no `javaScriptHandlersForMainFrameOnly`
  (SEC-20): a frame inside the page can still reach the handler. The CSP
  allows only bundle and `blob:` frames.

- **Retry after a failed module load** needs a page reload (app restart):
  `packages/docs` keeps the rejected promise (`compilerPromise` in
  `convert/pdf.ts`, `instance` in `convert/odt.ts`). The fix (reset on
  failure) belongs to the docs package.
- **Module server** `office.chuk.chat/assets/` is not deployed (section 7).
- **Originals of chat files** exist only on the device that sent them
  (section 6).
- **odp** cannot be imported by the page yet.
- Web side, seen 2026-12-23: a new document needs the sync server
  (`POST /v1/docs`); offline creation comes with the sync agent. The title
  in the page's title bar is cut short at 1280 px ("Ang...docx").
- Linux notices make the view 44 px shorter for 4 s: the page moves down
  while the bar shows.
- Test runs: a `flutter build apk` in the same checkout once left a
  Vulkan-only `build/unit_test_assets/shaders/ink_sparkle.frag`; every widget
  test with an ink splash then failed ("runtime stage data for current
  backend (SkSL)"). Delete `build/unit_test_assets` and run the tests again.

## 9. Office in the chat

With `FEATURE_OFFICE` the chat's AI makes and edits Office documents during
a conversation, and the user sees them next to the chat: on desktop as a tab
of the chat's side panel (`PreviewKind.office`, the artifact deck), on a
phone (or a window too narrow for the panel) as the full Office screen over
the chat. It is the real collaborative document: the user can type in it
while the AI works, and every document lands in the user's Office list.

Tools (`lib/features/office/chat/office_chat_tools.dart`, skill
`assets/skills/office/SKILL.md`; registered in `tool_registry.dart`,
`tool_executor.dart` and `_nonFactualToolNames` of `tool_call_handler.dart`):

| Tool | What |
|---|---|
| `office_create` | `type` docs/sheets/slides, `title`, first content: `content` Markdown (docs) or CSV (sheets), `rows` (sheets), `slides` outline |
| `office_open` | a document of the user's index by title words or id; no query lists them |
| `office_read` | the toolset's read view (stable ids) and the editor's tools with parameters |
| `office_edit` | one `OfficeToolset` call: `tool` + `args` |
| `office_render` | `doc_render` / `sheet_render` / `slide_render`; the PNG goes to the model as a user message after the tool results (native tool path, `ToolExecutionResult.modelImages`) |
| `office_export` | `exportFile(format)`, the file stored encrypted and shown as a file card (`SandboxArtifactPayload`, origin `office`) |

Flow: the tool finds the chat's `OfficeChatSession`
(`lib/features/office/chat/office_chat_session.dart`; one per chat, its
own `OfficeHostController` and the same sealed index) and shows its view
through the opener the chat screen bound (`OfficeChatHostBinding` in
`chat_ui_desktop.dart` / `chat_ui_mobile.dart`). A chat that is not on
screen has no opener: its tool calls fail instead of acting on the chat in
front. Then it sends `aiExecute { callId, op, docId?, args }` (ops `create`,
`status`, `read`, `edit`, `export`) and waits for the page's `aiResult
{ callId, ok, result, image?, docId?, app?, title?, fileTransferId? }`. An
export's file comes first as `saveFile` parts with transfer id
`<callId>-file`; the session keeps AI transfers away from the save dialog.
The page side is `office/app/src/bridge/ai-bridge.ts` (only for the two host
transports, never for a framing page) with the editor registry
`ai-editors.ts`. `office_create` uses the page's `createDoc` and opens
`/d/<id>`; the first content is the first toolset call (`doc_insert_after`,
`sheet_set_cells`, `slide_generate_from_outline`). Edits run with
`ctx = { runId: callId, toolCallId: callId }`, so undo removes one AI step.

Every successful result ends with `office_doc_id: <id>`. The message bubble
draws one card per document under its last tool call (`OfficeToolCard`,
hooked into `_artifactCardsByCall` in `bubble/tools.dart`) with
"In Office öffnen": the chat's panel, or the full Office screen.

When the panel is closed or the tab switched, the page goes; the next tool
call opens it again and the session opens its current document in the new
page. When the user opens another document in the panel, "this document"
in the chat means that one.

Tests: `flutter test test/features/office/chat` (tools against a fake
page, cards, links), `npx vitest run src/bridge/ai-bridge.test.ts` in
`office/app`.
