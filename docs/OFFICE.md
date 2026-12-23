# Chuk Office in the app

Status: 2026-12-23, first version (Plane epic CHAT-407). Chuk Office (Docs,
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
then `vite build --base /` into a temp folder, and swaps the result into
`assets/office/`. A failed build leaves the old bundle in place. It refuses a
bundle with files deeper than `assets/<file>`: Flutter asset folders are not
recursive, so a new subfolder must be added to `pubspec.yaml` first.

**Base `/`, not `./`.** The web app uses a browser router whose `basename`
comes from the Vite base. With `./` the basename is `.`, no route matches and
the page stays blank (checked 2026-12-23). The app serves the bundle at the
origin root, so `/` is right.

Sync server: `OFFICE_SYNC_URL` (default `wss://office.chuk.chat`, not
deployed yet). The script passes it to the bundle as `VITE_OFFICE_SERVER`; the
app reads the same name as a `--dart-define` (`lib/features/office/office_config.dart`)
for the page's CSP. Use the same value for both. The editor works offline
without the server.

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
gets a CSP: scripts only from the bundle plus `'wasm-unsafe-eval'`, styles
`'unsafe-inline'` (the theme tokens are inline), connections to the bundle,
`https:`/`wss:` (sync server, the AI pane's model URL) and a plain `ws:`
sync URL when one is set for local work. The server holds no secret.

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
with `openOfficeScreen(context, document: ...)` on the root navigator. The
logic is in `OfficeHostController`
(`lib/features/office/services/office_host_controller.dart`); the messages are
in `lib/features/office/bridge/office_bridge_protocol.dart`.

- On `ready` the app sends, in this order: `setUser` (Supabase user id, the
  profile display name or "Ich", a colour from the id), `setTheme` (`light`,
  `dark`, or `kontrast` for high contrast; it follows the app theme), then
  `openDocument` when a document waits. If `ready` went out before the app
  listened, a probe after the page load (`kOfficeProbeScript`) finds the bridge.
- `setAccessToken` (added by office/app on 2026-12-23): the Supabase access
  token for the page's AI provider "chuk", sent on ready and after every
  refresh from `auth.onAuthStateChange`, null when signed out. The page keeps
  it in memory only. The debug entry sends none.
- `title`: the header title. `dirty`: a cloud mark in the header ("Nicht
  synchronisiert"). `route`: the page's path; it decides Back.
- Back (header chip, Android back): on any page except `/` it runs
  `history.back()` in the page; on `/` it closes the screen.
- `shareRequested`: Android, iOS and macOS open the system share sheet with
  the link; Linux and Windows copy it and say "Link kopiert". Without a link
  the app says to create one in the share dialog first.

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

## 6. Not done yet

- **Open a chat attachment in Office.** A sent docx/xlsx/pptx keeps only its
  Markdown in the chat (`_SentDocumentCard` in
  `lib/features/chat/messages/bubble/images.dart`), so the original bytes are
  gone, and the bridge has no import command. Needs: keep the original file
  (encrypted, like images), a bridge command `importFile { name, mime, bytes }`
  in `office/app`, and an "In Office öffnen" action on `ChatFileCard`
  (`OfficeApp.forFileName` already maps the kinds).
- **Keys of documents made in the page.** The web app creates documents and
  keeps their keys in its IndexedDB; the bridge has no event that hands them
  to the app. A `documentKeys` event (or a sealed index sync from
  `@office/sync`) would let `OfficeDocumentIndex` back them up and survive a
  new origin.
- **Sync URL at run time.** The page reads the sync server at build time; a
  `setConfig { syncUrl }` command would let one bundle serve all builds.
- **Web side, seen in the first headless run (2026-12-23):** a new document
  needs the sync server (`POST /v1/docs`); without one "Leeres Dokument" does
  nothing, so the editor is not yet offline-first for new files. A document
  first seen on a device waits for the server ("Das Dokument ist noch nicht
  auf diesem Gerät"). The status stayed "Verbinde …" with a local
  `office/server` although its WebSocket opened (also in Chrome). A sheet
  cell typed a few seconds before the app was closed was gone after the
  restart (the IndexedDB write seems to be delayed).
- Desktop window title: the header shows the title; the OS window title is
  not set.
- Test runs: a `flutter build apk` in the same checkout once left a
  Vulkan-only `build/unit_test_assets/shaders/ink_sparkle.frag`; every widget
  test with an ink splash then failed ("runtime stage data for current
  backend (SkSL)"). Delete `build/unit_test_assets` and run the tests again.
- Linux: the native view is drawn above Flutter, so a snackbar at the bottom
  is hidden under it while the page is shown.
