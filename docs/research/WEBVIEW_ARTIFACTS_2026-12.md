# HTML artifacts with live JavaScript: WebView research (2026-12)

Goal of the owner: the app shows HTML artifacts with real JavaScript, live, in
the artifact panel. This is the same as Claude Desktop artifacts: interactive
pages, 3D with three.js, charts. A user can also share an artifact by a link.

This document records what we have now, what the Flutter WebView packages can
do at the end of 2026, a fallback for platforms without a WebView, and the
security rules. It is research only. No code changed.

Sources: pub.dev pages and changelogs, GitHub READMEs and the GitHub API, read
on 2026-12-02. Raw page copies are in `_scratch/webview_research/`.

## 1. What we have now

### 1.1 Code paths

| Part | File | What it does |
|---|---|---|
| Entry widget | `lib/features/artifacts/preview/html_artifact_view.dart` | Conditional export: `_io` on native, `_web` on web. |
| Native | `lib/features/artifacts/preview/html_artifact_view_io.dart` | `flutter_inappwebview` 6.1.5, `initialData` with base URL `about:blank`. JavaScript on. File access off. Popups off. `http(s)` links go to the system browser. On Linux it calls `LinuxWebView.html`. |
| Web | `lib/features/artifacts/preview/html_artifact_view_web.dart` | `<iframe srcdoc sandbox="allow-scripts">`, no `allow-same-origin`. Opaque origin. |
| Linux (slim, shipped) | `lib/shared/browser/linux_webview.dart` | No inline view. A button writes the HTML to a temp file and opens `file://` in the default browser. |
| Linux (full, CI only) | `ci/linux_full/apply.sh`, `ci/linux_full/lib/widgets/linux_webview.dart` | Injects `webview_cef: ^0.2.2`, patches `main.dart` and `linux/runner/main.cc`, wraps the HTML in a CSP page with a sandboxed iframe. |
| Source view | `lib/features/artifacts/preview/html_artifact_view_source_fallback.dart` | Plain text view. Used by the CEF variant as a fallback. |
| Callers | `lib/features/artifacts/widgets/artifact_panel.dart:955`, `lib/features/chat/documents/chat_document_view.dart:352` | The artifact panel and the document viewer. |
| Model prompt | `lib/features/tools/services/tool_prompt_builder.dart:974` | Tells the model: "HTML apps/pages (type: html, rendered in a sandboxed webview)". No rule about CDN scripts. |

Other WebViews in the app: `webview_flutter` 4.14.1 shows the noVNC agent
screen on phones (`lib/features/agents/browser/vnc_local_server.dart`, loopback server with a
256-bit token). Excalidraw no longer uses a WebView (native `markdraw`).

### 1.2 How an HTML artifact renders today

| Platform | Today | JS | three.js / WebGL |
|---|---|---|---|
| Android | Inline, system WebView (Chromium) | Yes | Yes |
| iOS | Inline, WKWebView | Yes | Yes |
| macOS | Inline, WKWebView. App sandbox is off (`Release.entitlements`). | Yes | Yes |
| Windows | Inline, WebView2 (needs the WebView2 runtime, missing on some Windows 10) | Yes | Yes |
| Web | Inline, sandboxed iframe | Yes | Yes |
| Linux (released builds) | No inline view. "Open in browser" button, `file://` temp file. | In the browser only | In the browser only |
| Linux `-full` | Inline, CEF. Not released (see 1.3). | Yes | Yes |

On every native platform the artifact page can load scripts from any CDN and
can call `fetch` to any host. Nothing blocks the network.

### 1.3 The disabled "Linux browser" build

The owner remembers a Linux build with a browser. It is the `-full` variant:

- Commits: `f36ec194b` (feat, CEF for Excalidraw and HTML), `7e003a4a3`
  (patch `main.cc`, strip bundle), `749f79b61`, `2bfc7dd2f` (2026-04),
  `aceb67ef5` (2026-05-24, Excalidraw moved to native, the last touch).
- CI jobs `build-linux-x64-full` and `build-linux-arm64-full` in
  `.github/workflows/build-cross-platform.yml`. They run only when the inputs
  `build_linux_x64_full` / `build_linux_arm64_full` are true. They have
  `continue-on-error: true`.
- The last release runs (2026-09-24, 2026-09-30) show both jobs as
  "skipped". Release v1.0.114 has no `-full` asset. So the variant is
  disabled in practice, not deleted.
- Size: CEF `libcef.so` is about 1.4 GB with debug info, about 210 MB after
  `strip`. `docs/LINUX_BUILDS.md` says the `-full` packages do not fit the
  GitHub Pages apt/dnf repo (100 MB per file).
- Stale pin: the CI injects `webview_cef: ^0.2.2`. Upstream is now 0.6.2
  (CEF 149, breaking changes since 0.5.0). The swap will most likely not
  build on Flutter 3.50 without work.

### 1.4 Sharing today

- `docs/ARTIFACTS_HOSTING.md`: tools `create_artifact` / `update_artifact`
  publish HTML to `https://artifacts.chuk.chat/a/<id>` (service repo
  `~/git/chuk-artifacts`, one commit `c8de768`, 2026-08-26).
- The flag `kFeatureArtifactHosting` is **on by default**
  (`lib/app/config/platform_config.dart:91`).
- **Finding:** `artifacts.chuk.chat` does not resolve in DNS
  (2026-12-02, `resolvectl query`: "not found"). The service is not deployed.
  The tools are on, so a model call to them fails.
- **Finding:** the hosted CSP is `script-src 'unsafe-inline' 'unsafe-eval'`,
  `img-src 'none'`, `connect-src 'none'`. A page that loads three.js or
  Chart.js from a CDN does not work there. Inline-only pages work.
- `docs/HERENOW_CONNECTOR.md`: the Agents side can publish a folder to
  here.now (anonymous, public, 24 h expiry, approval gate). This is for agent
  runs, not for the chat artifact panel.

## 2. Flutter WebView packages, state at 2026-12

| Package | Version / date | Platforms | Engine | Status |
|---|---|---|---|---|
| `flutter_inappwebview` | 6.1.5 stable (about 2 years old). 6.2.0-beta.3 (about 10 months old). | Android, iOS, macOS, Windows, web. Linux only in the beta. | System WebView, WKWebView, WebView2; Linux: WPE WebKit | Last commit on GitHub 2026-02-10. 231 open issues. Slow maintenance. |
| `flutter_inappwebview_linux` | 0.1.0-beta.1 (about 10 months old) | Linux | WPE WebKit 2.x (WPEPlatform or WPEBackend-FDO) | "Initial implementation". Needs WPE WebKit, which most distros do not ship in the needed form. Bundling copies `libWPEWebKit-2.0.so` (about 160 MB). |
| `webview_flutter` (official) | 4.14.1 (about 4 months old) | Android, iOS, macOS | System engines | Stable. No Windows, no Linux. |
| `webview_flutter_linux` | 0.1.0-dev.2 (about 3 months old), unverified uploader, 0 likes | Linux | Host WPE WebKit 2.52+ with WPE Platform | Experimental. Debian testing / Arch only. Not usable for us. |
| `webview_windows` | 0.4.0 (about 2 years old) | Windows | WebView2 | Last push 2025-06. No reason to use it; inappwebview covers Windows. |
| `webview_cef` | 0.6.2 (about 3 months old) | Windows, macOS, Linux x64/arm64, eLinux | CEF 149 (Chromium 149), Flutter texture | Active: last commit 2026-11-10 ("run CEF on X11 when there is an X server"). 243 stars, 49 issues. Linux uses a CPU copy, not zero-copy. Downloads about 330 MB CEF on first build. |
| `desktop_webview_window` | 0.4.3 (17 days old), mixin.dev | Windows, Linux, macOS | WebView2, WebKitGTK 4.1/4.0, WKWebView | Active. Opens a **separate native window**, not an inline widget. |
| `webview_all` | 1.5.3 (published on 2026-12-02), verified publisher | Android, iOS, macOS, Windows, Linux, web, OHOS | Linux: WebKitGTK 4.1 in a `GtkOverlay` | Very active. `webview_flutter` API. Changelog has many Linux fixes, also "WebView visibility on Wayland with Flutter 3.50". Native overlay, not a texture: clipping and transforms have limits (the changelog hides the view when GTK cannot show a transform). |
| `flutter_linux_webview` | 0.1.3 (about 2 years old) | Linux | CEF 96 | Dead. Hangs on Flutter 3.16. Do not use. |

### 2.1 Linux options in detail

There are three ways to get a browser engine on Linux:

1. **WebKitGTK from the system** (`libwebkit2gtk-4.1-0`). It is on Ubuntu
   22.04+, Debian 12+, Fedora (`webkit2gtk4.1`), Arch. This PC has 2.52.6.
   Cost in our package: about 0 MB, one more dependency. Package that uses it
   inline: `webview_all`. Package that uses it as a window:
   `desktop_webview_window`. Known risk from Tauri (also WebKitGTK): WebGL and
   DMA-BUF problems on NVIDIA and some Wayland setups. The common workaround is
   `WEBKIT_DISABLE_DMABUF_RENDERER=1`. Test three.js on the owner's NVIDIA PC.
2. **WPE WebKit** (`flutter_inappwebview_linux`, `webview_flutter_linux`).
   Clean texture design, but the runtime is not in stable distros in the
   needed version. We would have to build WPE from source and bundle about
   160 MB. Beta only. Not recommended now.
3. **Chromium via CEF** (`webview_cef` 0.6.2). Same engine on every distro,
   best web compatibility. Cost: about 210 MB stripped per architecture, a
   runner patch (`initCEFProcesses`), a long first build. CEF runs with
   `--no-sandbox` on Linux in this plugin family. A renderer bug then lands in
   the app process, which holds the Supabase session and the encryption key
   (the `-full` widget comment says the same).

### 2.2 Packaging impact on Linux

| Format | WebKitGTK (system) | CEF bundled |
|---|---|---|
| `.deb` | Add `libwebkit2gtk-4.1-0` to `Depends` in `scripts/linux_repo/make_deb.sh`. Fits the Pages apt repo. | `-full` package exists, about 210 MB+. Does not fit the Pages repo. |
| `.rpm` | Add `webkit2gtk4.1` to `Requires` in `make_rpm.sh`. | Same as `.deb`. |
| AppImage | AppImage normally uses the host WebKitGTK. WebKitGTK helper processes have fixed paths, so bundling it is hard. If the host has no WebKitGTK, fall back to the browser (section 3). | Works, big file (`-full` AppImage job exists). |
| Flatpak | Our manifest `dev.chuk.chat.yml` uses `org.freedesktop.Platform` 23.08 (end of life). The `org.gnome.Platform` runtime ships WebKitGTK. Move to the GNOME runtime and WebKitGTK costs 0 MB in our app. | Chromium in Flatpak needs `zypak` for its sandbox. More work. |

### 2.3 Other platforms

- **Android, iOS, macOS:** keep `flutter_inappwebview` 6.1.5 or move to
  `webview_flutter` (already a dependency, official, smaller). Both use the
  system engine. Binary cost: about 0 MB.
- **Windows:** `flutter_inappwebview` (WebView2) works today. WebView2 runtime
  can be missing on Windows 10; then fall back to the browser (section 3).
  `webview_all` also covers Windows.
- **Web:** keep the sandboxed iframe.

## 3. Fallback: open in the system browser

Use this when no WebView is available: Linux without WebKitGTK, Windows
without WebView2, or a WebView that fails to start.

### 3.1 Local loopback server (offline, private)

Replace the `file://` temp file in `lib/shared/browser/linux_webview.dart` with a
small loopback server, built like `lib/features/agents/browser/vnc_local_server.dart`:

- Bind to `127.0.0.1`, port 0 (random).
- Path contains a token of 256 random bits (`Random.secure`). Compare it in
  constant time. Wrong token: 404.
- Check the `Host` header (`127.0.0.1:<port>` only). This stops DNS
  rebinding.
- Serve one wrapper page with a CSP header and the artifact in
  `<iframe sandbox="allow-scripts" srcdoc=...>`.
- Serve allowlisted libraries (three.js, Chart.js, D3) from app assets on the
  same server, so CDN access is not necessary and the page works offline.
- Stop the server after a time limit (for example 30 min) or when the panel
  closes.

Why not `file://`: a `file://` page has browser rules that change per browser.
It cannot get a CSP header. The temp file stays on the disk.

### 3.2 Hosted share link

Use the hosted service for "share by link", not for normal viewing. Normal
viewing must stay local: the chat is end-to-end encrypted and a hosted page is
public.

- Deploy `chuk-artifacts` (DNS `artifacts.chuk.chat`, Supabase migration,
  `.env` in Dokploy). Until then, set `FEATURE_ARTIFACT_HOSTING` default to
  `false`, or the model calls a dead host.
- Add a script allowlist to the hosted CSP, for example
  `script-src 'unsafe-inline' 'unsafe-eval' https://cdnjs.cloudflare.com`
  (pinned versions), or better a self-hosted library path on the artifacts
  origin. Without this, three.js pages fail when shared.
- Keep `connect-src 'none'` and `frame-src 'none'`. Think about `img-src`:
  `'none'` blocks `data:` images and also canvas textures from images.
  `blob:` for canvas output is a possible small opening.
- Show a clear "This makes the page public" step before upload. Add a
  "Delete link" action (owner-scoped `DELETE`).
- here.now is an alternative for Agents runs only (24 h, anonymous). It is
  not good for chat sharing: third-party host, expiry, no takedown control.

## 4. Security rules for artifact JavaScript

The artifact HTML comes from the model. Treat it as hostile. A prompt
injection in a web page or file can make the model write a page that tries to
steal data.

### 4.1 Rules

1. **Separate origin.** The artifact must never run in the app's origin.
   - Web: `sandbox="allow-scripts"` without `allow-same-origin` (done).
   - Native: load a wrapper page, put the artifact in a sandboxed `srcdoc`
     iframe, like the CEF variant does. Today native loads the artifact as
     the top document with base `about:blank`.
2. **CSP on the wrapper.** For example:
   `default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval' <lib origin>;
   style-src 'unsafe-inline' <lib origin>; img-src data: blob:;
   font-src data: <lib origin>; connect-src 'none'; frame-src 'self' data: about:;
   form-action 'none'; base-uri 'none'`.
   `connect-src 'none'` is the important line: the page cannot send data out
   with `fetch`, XHR or WebSocket. A `srcdoc` iframe inherits the CSP of its
   parent.
3. **No network navigation.** Keep `shouldOverrideUrlLoading`: only
   `about:`, `data:`, `blob:` stay in the view; `http(s)` opens in the system
   browser after a user click. Do not allow `allow-top-navigation` or
   `allow-popups` in the sandbox.
4. **No bridge to Dart.** Register no JavaScript handlers for artifacts.
   Note: `flutter_inappwebview` 6.1.5 injects its bridge
   (`window.flutter_inappwebview`) in all frames and cannot turn it off. The
   setting `javaScriptBridgeEnabled: false` exists only in 6.2.0-beta. With a
   sandboxed iframe and no handlers, the risk is low. `webview_flutter` has no
   bridge unless we add a channel. This is one reason to prefer
   `webview_flutter` / `webview_all` for artifacts.
5. **No file access.** `allowFileAccess: false`,
   `allowFileAccessFromFileURLs: false`, `allowUniversalAccessFromFileURLs:
   false` (done for the last two; set the first on Android too). Never load
   artifacts from `file://`.
6. **No persistent storage.** Use incognito / non-persistent data store for
   the artifact WebView (`incognito: true` on Android/iOS, a non-persistent
   `WKWebsiteDataStore` on Apple, a private WebView2 profile on Windows). An
   opaque-origin iframe has no `localStorage` anyway.
7. **No tokens in the WebView.** Never pass the Supabase session, API keys,
   chat content or user data into the artifact page, its URL or its cookies.
8. **Process isolation.** System WebViews (Android, WKWebView, WebView2,
   WebKitGTK) run the page in a separate, sandboxed process. CEF in
   `webview_cef` on Linux runs with `--no-sandbox`. That is a reason to
   prefer WebKitGTK on Linux.
9. **Resource limits.** A page can run an endless loop or use much GPU. Give
   the user a "Stop" (dispose the WebView). Pause or dispose the view when the
   panel is not visible.

### 4.2 Libraries: CDN or bundled

three.js and Chart.js are large. The model will write
`<script src="https://cdn...">`. Options:

- **Bundled (recommended).** Ship pinned copies of three.js, Chart.js and
  D3 as app assets. Serve them on the loopback server, or with
  `shouldInterceptRequest` / a custom scheme. Tell the model in the prompt:
  "Use these exact URLs". Works offline. No third-party request. About
  1 to 1.5 MB more in the app.
- **CDN allowlist.** Allow only `https://cdnjs.cloudflare.com` in
  `script-src` (this is what Claude artifacts do). Simple. Each view leaks the
  user's IP to Cloudflare, and it fails offline.

## 5. Recommendation per platform

| Platform | Package | Status | Risk |
|---|---|---|---|
| Android | `webview_flutter` 4.14.x (already a dependency), or keep `flutter_inappwebview` 6.1.5 | Stable | Low. Remove inappwebview later to drop a slow-moving dependency. |
| iOS | Same as Android | Stable | Low |
| macOS | Same as Android | Stable | Low. App sandbox is off; the WebView process is still sandboxed by WebKit. |
| Windows | `flutter_inappwebview` 6.1.5 (WebView2) now; `webview_all` as a later single-API option | Stable | Medium: WebView2 runtime can be missing on Windows 10. Fall back to the browser. |
| Linux | `webview_all` (WebKitGTK 4.1, system library) behind a runtime check; browser fallback through a loopback server | Active, new | Medium: GtkOverlay limits (clipping, transforms, overlays above the view), WebGL on NVIDIA/Wayland. Must be tested on the owner's PC. |
| Linux (alt.) | `webview_cef` 0.6.2 in the existing `-full` variant | Active | High cost: about 210 MB, no Pages repo, `--no-sandbox`, `apply.sh` pins 0.2.2 and must be redone. |
| Web | Sandboxed iframe (keep) | Stable | Low. Add a CSP meta in `srcdoc` wrapper for `connect-src 'none'`. |

## 6. Recommended plan (10 lines)

1. Turn `FEATURE_ARTIFACT_HOSTING` default off until `artifacts.chuk.chat` is deployed; the host does not resolve today.
2. Build one secure wrapper (CSP with `connect-src 'none'` + `sandbox="allow-scripts"` iframe) and use it on every platform.
3. Ship pinned three.js, Chart.js, D3 as assets; tell the model the exact URLs; no CDN at view time.
4. Android, iOS, macOS, Windows: keep the current inline WebView, add the wrapper, `incognito`, `allowFileAccess: false`.
5. Linux: add `webview_all` (WebKitGTK 4.1) as the inline view; add `libwebkit2gtk-4.1-0` / `webkit2gtk4.1` to deb/rpm dependencies.
6. Linux: check for WebKitGTK at run time; if it is missing (AppImage on a bare system), use the browser fallback.
7. Replace the `file://` fallback with a token-protected loopback server (pattern of `vnc_local_server.dart`), which also serves the libraries.
8. Move Flatpak to `org.gnome.Platform` (ships WebKitGTK) and off the end-of-life freedesktop 23.08 runtime.
9. Retire the `-full` CEF variant (or upgrade `apply.sh` to `webview_cef` 0.6.x only if WebKitGTK fails the WebGL test).
10. Deploy `chuk-artifacts` with a library allowlist in its CSP, add an explicit "make public" step and a "delete link" action for sharing.

## 7. Open questions to test before the build

- Does `webview_all` render three.js at full frame rate on the owner's NVIDIA
  PC under X11 and Wayland, inside the artifact panel (rounded corners,
  resize, scroll)?
- Do Flutter overlays (menus, dialogs, tooltips) draw above the GtkOverlay
  WebView, or does the WebView cover them?
- Does WebView2 render inside the Windows artifact panel at the same quality
  as today with the new wrapper?
- Does `shouldInterceptRequest` (or a custom scheme) work on all four native
  platforms for the bundled libraries, or is the loopback server simpler?

## 8. Implemented (2026-12-02)

Steps 1 to 9 of the plan are in the code. Step 10 (deploy `chuk-artifacts`) is open.

| Step | Where |
|---|---|
| 1. Hosting flag off | `lib/app/config/platform_config.dart` (`FEATURE_ARTIFACT_HOSTING` default `false`; `getent hosts artifacts.chuk.chat` returned nothing) |
| 2. One wrapper | `lib/features/artifacts/html/artifact_wrapper.dart`: CSP (`connect-src 'none'`, scripts only from the library path), artifact in `<iframe sandbox="allow-scripts" srcdoc>`, the same CSP also as `<meta>` in the artifact head. Web uses it too (`html_artifact_view_web.dart`). |
| 3. Bundled libraries | `assets/artifact_libs/`: three.js r128 + OrbitControls (MIT), Chart.js 4.4.1 (MIT), D3 7.9.0 (ISC), about 1.1 MB, unchanged npm files, `LICENSES.txt`. Catalogue and CDN-URL rewrite: `lib/features/artifacts/preview/artifact_libs.dart`. The model gets the jsDelivr URLs in the ARTIFACTS prompt section (`tool_prompt_builder.dart`). |
| 4. Native inline | `lib/features/artifacts/preview/html_artifact_view_io.dart`: the page comes from the loopback server, `incognito`, `allowFileAccess: false`, `allowContentAccess: false`, `useShouldOverrideUrlLoading: true` (the old callback never ran without it), permission requests denied. |
| 5. Linux inline | `webview_all_linux` (only the Linux implementation, not the app-facing `webview_all`), `lib/features/artifacts/html/linux_inline_webview.dart`, ephemeral WebKit context. deb/rpm depend on `libwebkit2gtk-4.1-0` / `webkit2gtk4.1`; CI installs `libwebkit2gtk-4.1-dev`. |
| 6. Run-time check | `lib/features/artifacts/html/linux_webkit_check.dart` (looks for `WebKitWebProcess`; `CHUK_ARTIFACT_WEBVIEW=browser|inline` overrides). A view that fails at run time also falls back. |
| 7. Loopback server | `lib/features/artifacts/html/artifact_local_server.dart`: 256-bit token, constant-time compare, Host check, library allow-list, per-page id, browser pages expire after 30 min, stops when idle. Replaces the `file://` temp file in `lib/shared/browser/linux_webview.dart`. |
| 8. Flatpak | `dev.chuk.chat.yml` on `org.gnome.Platform` 50. Not built yet. |
| 9. `-full` retired | `docs/LINUX_BUILDS.md`, `ci/linux_full/apply.sh`, workflow input descriptions. Jobs not deleted. |

Navigation: only `about:`, `data:`, `blob:` and the app's own loopback URLs load. A web link is never opened by the page; the app shows "Link: host" with an "Open" button, so a script cannot carry data out through a browser navigation.

Headless check (WebKitGTK 2.52, Xvfb, this wrapper and these files): three r128 with OrbitControls renders a WebGL cube, Chart.js and D3 draw; fetch, XHR, external image, localStorage, `parent.document` and `window.open` are all blocked; a CDN script that is not shipped (lodash) does not load.

Still to test by hand: the inline Linux view in the real app on the NVIDIA PC (X11 and Wayland, WebGL frame rate, resize, Flutter menus above the GtkOverlay), Android/iOS/macOS/Windows with the loopback page, and a real Flatpak build on the GNOME runtime.
