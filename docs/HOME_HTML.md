# Home as an HTML page (CHAT-362)

Status: 2026-12-21, first version. Owner request: Home is one HTML page that
the user can change completely, the date header too. The page is made of
widgets ("track my push-ups"). The model changes Home from any chat. The page
runs in the app's sandboxed WebView, the same path as HTML artifacts.

This file is the contract between the page, the app and the model tools.
When you change it, change the code and the tests with it.

## 1. The document

There is one Home document per user. It is JSON. The server never sees it in
plain text (§3).

```json
{
  "format": 1,
  "css": "page-level CSS (optional)",
  "header": null,
  "widgets": [
    {
      "id": "pushups",
      "title": "Push-ups",
      "size": "half",
      "html": "<div class=\"big\"></div><button data-add=\"10\">+10</button>",
      "css": ".big{font-size:32px}",
      "js": "w.el.querySelector('button').onclick = () => { ... w.save(state) }",
      "state": {"goal": 100, "entries": [{"at": "2026-12-21T08:10:00+01:00", "value": 30}]},
      "source": null
    }
  ],
  "host_sync": {"version": 7, "at": "2026-12-21T08:10:00+01:00"}
}
```

- `css`: CSS for the whole page. It may change everything, also the grid.
- `header`: HTML of the top of the page. `null` gives the default header
  (greeting and date, in the device language). `""` shows no header.
- `widgets`: an ordered list. The order is the order on screen.
  - `id`: `[a-z0-9_-]{1,40}`, unique.
  - `title`: 1 to 60 characters. The model and the history use it.
  - `size`: `half` (one column) or `full` (the whole row).
  - `html`, `css`, `js`: the widget. The JS runs once per page load, in its
    own function, with `w` (§4) as its argument.
  - `state`: a small JSON object. Taps change it through the bridge (§4).
  - `source`: `null`, `"host:<id>"` for a widget that came from the old
    host dashboard (§7), or `"builtin:weather"` (§9).
- `host_sync`: the last host dashboard version that the app imported (§7).

Limits (the client checks them before every write, the tools say why a
write is refused):

| item | limit |
|---|---|
| widgets | 40 |
| widget `html` | 32 KiB |
| widget `css` | 16 KiB |
| widget `js` | 32 KiB |
| widget `state` (JSON) | 32 KiB |
| page `css` | 32 KiB |
| `header` | 16 KiB |
| whole document | 256 KiB |

Validation also refuses control characters, and JS that uses the network
(`fetch`, `XMLHttpRequest`, `WebSocket`, `EventSource`, `sendBeacon`,
`importScripts`). The CSP blocks these calls anyway; the refusal tells the
model at once.

## 2. Versions and history

- Each write by the model (`home_update`) or by a restore makes a new
  version: `version` + 1.
- A tap (a widget state change from the page) changes the newest version in
  place. So 50 taps do not push the model's edits out of the history.
- The server keeps the newest 20 versions. Older rows are deleted after a
  write.
- `restore` takes the design (page CSS, header, widget HTML, CSS, JS, order,
  size, title) of an old version. It keeps the current `state` of each widget
  that has the same id. So an undo never loses tracker data.

## 3. Storage

- Table `public.home_pages` (`supabase/migrations/20261221000000_home_pages.sql`):
  `user_id`, `version`, `ciphertext`, `created_at`, `updated_at`. Primary key
  `(user_id, version)`. RLS: a user reads and writes only own rows.
- `ciphertext` is the document sealed with the user's chat key, exactly like
  a chat payload: `EncryptionService.encryptChatPayload` (compressed frame,
  AES-256-GCM, envelope `v:"2"`, docs/CHAT_PAYLOAD_FORMAT.md). The server
  sees only the user id, the version number and the times.
- A new version is an insert. Two writers that both want version N+1 get a
  primary-key conflict; the second one reads again and applies its change
  again.
- Offline cache: the SQLite `kv_cache`, key `home_html_v1_<user id>`, holds
  the last document and its version in plain text (as chats are, see
  CLAUDE.md "Local Cache Architecture"). Home draws from the cache at once and
  then reads the server.
- Taps that are not yet on the server wait in `home_html_v1_<user id>_pending`
  and go out on the next save or start.

## 4. The page and the bridge

The app builds the page from the document: theme variables, a light base
style, the header, then each widget in
`<section class="w" data-id="…" data-size="half|full">`. The page runs in
the artifact sandbox (`lib/features/artifacts/html/artifact_wrapper.dart`):

- The page is an `<iframe sandbox="allow-scripts">` with an opaque origin:
  no cookies, no storage, no access to the app or its tokens.
- CSP `connect-src 'none'` in the page. Scripts only inline or from the
  app's shipped libraries (Chart.js, D3, three.js). No network.
- Only the wrapper page (same origin as the app's loopback server) may talk
  to the app, and only to `/<token>/home/<page id>/` on that server. The
  page itself cannot: its own CSP forbids all connections, and it does not
  know the token.

The page has one global object, `chuk`:

| call | what it does |
|---|---|
| `chuk.widget(id)` | the widget object `w` (also given to the widget JS) |
| `w.el` | the widget's `<section>` element |
| `w.state` | the current state (a copy of the stored JSON) |
| `w.save(state)` | stores the new state. The page updates at once (the widget draws itself); the app saves it to the cache at once and to the server a moment later |
| `w.onState(fn)` | `fn(state)` runs when the state changes from outside (another device, the model) |
| `chuk.ask(prompt)` | opens the assistant with the prompt in the composer. The user must press Send. The page can never start a model call. |
| `chuk.device` | `"phone"` or `"desktop"` |
| `chuk.dark` | `true` in dark mode |
| `chuk.now()` | the current time (a `Date`) |

Theme variables on `:root`: `--bg`, `--surface`, `--surface-2`, `--text`,
`--muted`, `--accent`, `--on-accent`, `--outline`, `--good`, `--warn`,
`--bad`, `--radius`, `--gap`, `--font`.

Messages: the page posts a JSON string to the wrapper (`{"t":"state",…}` or
`{"t":"ask",…}`), at most 64 KiB. The wrapper checks that it came from its
own frame and sends it to the app with a `POST …/msg`. The app sends events
back through a long poll `GET …/events`: `state` (new widget states, no
reload) and `swap` (new HTML: the wrapper loads the new page in a hidden
frame and shows it only when it is ready, so nothing flickers).

## 5. Sizes

The model gets these numbers from the skill and from `home_read`:

- Phone: the page is 360 to 430 px wide. The grid has 2 columns, gap 12 px,
  side margin 16 px. A `half` widget is about 160 to 190 px wide.
- Desktop: the page is 600 to 1100 px wide (the content is at most 1120 px).
  From 720 px on, the grid has 4 columns; a `full` widget spans 2.
- The page scrolls. The top of the page starts under the app's top bar.

## 6. Rendering

- Android: `flutter_inappwebview` (system WebView). Linux: the WebKitGTK
  inline view (`linux_inline_webview.dart`, `LinuxPreviewSurface`), the path
  that was fixed for flicker. Under `flutter test`, on the web, and on Linux
  without WebKit, Home shows a plain fallback list.
- No white flash: the WebView background, the wrapper and the page body all
  get the theme background before the first paint (Android: transparent
  WebView over the Flutter background; Linux: `setBackgroundColor`).
- The view starts under the top chrome, never under it: on Linux the native
  view is drawn above Flutter, so nothing of Flutter may lie over it.
- Home stays mounted once it was shown (phone and desktop). A tab switch
  hides it; it does not reload it.
- The "Ask …" pill and the phone's Home composer are gone. A user who wants
  an ask box asks the model for one; it uses `chuk.ask`.

## 7. The old native dashboard and the Agents host

- The host (`agents/`, docs/DASHBOARD.md) keeps its `dashboard` tool and its
  own store. Agents threads run their tools on the host, and the host does
  not have the user's chat key. So the host cannot write the encrypted Home
  document.
- The app is the bridge. Each `dashboard_state` from the host goes through
  `mergeHostDashboard` (`lib/features/home/services/home_host_import.dart`):
  - A host widget that Home does not have is added with a ready template
    (tracker, checklist, note, metric, prompts; other types as a simple
    card), `source: "host:<id>"`, all its data in `state`.
  - A linked widget that the host changed later than `host_sync.at`: a
    tracker gets the host entries that are newer; other types get the host
    data as their new state. Its HTML stays (the user may have restyled it).
  - A widget the host removed stays on Home.
- So the owner's old tracker data comes over on the first start (no data is
  lost; the host store is not changed), and an agent that logs push-ups on
  the host still shows up on Home.
- Taps on Home change only the Home document, not the host store.

## 8. The model tools

Available in every plain chat of the Agents build (`kFeatureAgents`), where
Home exists:

- `home_read`: the document (all of it, or one widget with `widget_id`), the
  version, and the sizes. `history: true` lists the stored versions.
- `home_update`: one op or a list `ops`, stored as one new version:
  `set_widget` (add, or change the given fields of a widget; `builtin:
  "weather"` with `location` for §9), `remove_widget`,
  `move_widget`, `set_state`, `set_page` (`css`, `header`), `restore`
  (`version`). Optional `expected_version`.

Skill: `assets/skills/home-widgets/SKILL.md`. It gives the bridge, the sizes
and the theme variables, and tells the model to follow what the user asks,
with only light defaults.

## 9. The built-in weather widget

A widget with `source: "builtin:weather"` has empty `html`, `css` and `js`.
The app draws it with the pixel weather card of the chat (`pixel_weather/`).

- **State**: `location`, `weather` (the `<weather>` card map), `weather_for`
  (the place of that data) and `fetched_at`. Never pictures.
- **Pictures**: `home_weather_view.dart` paints one PNG per hour (scene, bars,
  knob) and one for the temperature. `HomeWebView` sends them to the page as
  this widget's `w.state`, first the current hour, then all 24. The page part
  (`home_weather_page.dart`) only swaps and scales them. The app ignores a
  `w.save` for this widget.
- **Fresh data**: `HomeWeatherRefresher` loads the weather when Home opens and
  the data is 60 minutes old. One try per opening; while Home stays open, one
  try per hour. A failure keeps the old data; from 3 hours on the widget
  shows its time. The call is `fetchWeatherCard` (`weather_tools.dart`), the
  same authenticated call as the `weather` tool.
- **Add it**: `home_update`, or the button on the weather page
  (`addWeatherToHome`).
- **Look at it**: `HOME_WEATHER_SHOTS=1 flutter test
  test/manual/home_weather_preview_test.dart` writes PNGs with headless Chrome.
