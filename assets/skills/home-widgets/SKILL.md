---
name: home-widgets
description: Use when the user wants to add or change a widget on Home.
allowed-tools: home_read home_update
metadata:
  version: "1.0"
---

# Home widgets

Home is the user's own start page in the app. It is one HTML page made of
widgets. You change it with `home_update` from any chat; it updates on all
devices of the user. Read it first with `home_read`.

## Follow the user

Build what the user asks for, how the user asks for it. The user decides
the look, the words, the size and the layout. If the user says little, keep
it plain: use the theme variables and the default card. Do not add extra
features, emoji or decoration that nobody asked for. Ask only when the
request is truly unclear.

## The page

- Each widget is `<section class="w" data-id="ID" data-size="half|full">`
  with your `html` inside. The app gives it a card look (background
  `var(--surface)`, radius `var(--radius)`, padding 16 px).
- Phone: the page is 360-430 px wide, 2 columns, gap 12 px, side margin
  16 px. A `half` widget is about 160-190 px wide. Keep `half` widgets to a
  number, a short label and at most 3 small buttons.
- Desktop: 600-1100 px wide (content max 1120 px). From 720 px on there are
  4 columns; a `full` widget spans 2.
- The page scrolls and starts under the app's top bar. Make taps at least
  40 px high.
- The header (greeting and date) is the default. `set_page` with `header`
  replaces it with your HTML; `header: ""` hides it; `reset_header: true`
  brings the default back. `set_page` with `css` styles the whole page,
  also the grid (`.home`, `.home-header`, `.home-grid`, `.w`).
- Scope widget CSS with `[data-id="ID"]` so it does not change other
  widgets.

## Theme

Use the CSS variables, so the widget fits light and dark mode:
`--bg`, `--surface`, `--surface-2`, `--text`, `--muted`, `--accent`,
`--on-accent`, `--outline`, `--good`, `--warn`, `--bad`, `--radius`,
`--gap`, `--font`. `<button>` has a default pill style;
`<button class="primary">` uses the accent. `chuk.dark` is true in dark
mode.

## The bridge (JS)

The widget `js` runs once per page load with `w` in scope:

- `w.el`: the widget's `<section>`.
- `w.state`: a copy of the widget's JSON state.
- `w.save(state)`: stores a new state (a tap). Draw the change yourself at
  once; the app saves it in the background.
- `w.onState(fn)`: `fn(state)` runs when the state changes from outside
  (another device, a `home_update`). Draw from the state in one function
  and call it from both places.
- `chuk.ask(prompt)`: opens the assistant with the prompt in the composer.
  The user must press Send.
- `chuk.now()`, `chuk.device` (`"phone"` or `"desktop"`), `chuk.locale`.

The page has no network: no `fetch`, XHR, WebSocket, no external scripts,
images or fonts. Images only as `data:` URLs or inline SVG. Chart.js, D3
and three.js load from their usual CDN URL (the app serves them). Keep data
in `state` (at most 32 KiB per widget); keep only recent entries.

## Example: push-up tracker

```json
{"op": "set_widget", "id": "pushups", "title": "Push-ups", "size": "half",
 "state": {"goal": 100, "entries": []},
 "html": "<div class=\"t\">Push-ups</div><b class=\"n\">0</b> <span class=\"g\"></span><div class=\"row\"><button data-v=\"10\">+10</button><button data-v=\"25\">+25</button></div>",
 "css": "[data-id=\"pushups\"] .n{font-size:32px} [data-id=\"pushups\"] .g{color:var(--muted)} [data-id=\"pushups\"] .row{display:flex;gap:8px;margin-top:10px}",
 "js": "const today = s => { const d = chuk.now().toDateString(); return (s.entries||[]).filter(e => new Date(e.at).toDateString() === d).reduce((a,e) => a + e.value, 0); };\nconst draw = s => { w.el.querySelector('.n').textContent = today(s); w.el.querySelector('.g').textContent = '/ ' + s.goal; };\nw.el.querySelectorAll('button').forEach(b => b.onclick = () => { const s = w.state; s.entries = (s.entries||[]).concat({at: chuk.now().toISOString(), value: +b.dataset.v}).slice(-300); w.save(s); draw(s); });\nw.onState(draw); draw(w.state);"}
```

## Weather: use the built-in widget

For weather never write your own HTML and never put forecast data in
`state`. The app has a pixel-art weather widget. It draws itself, loads the
data and keeps it fresh; you give only the place:

```json
{"op": "set_widget", "id": "weather", "builtin": "weather", "location": "Kiel, Germany", "size": "full"}
```

`half` shows the scene and the temperature. `full` adds a 24-hour chart the
user can drag. No `weather` tool call is needed. If you do not know the
place, ask for it. To change the place, send `set_widget` with the same `id`
and a new `location`.

## Changing things

- Change only the fields you need: `set_widget` with just `css` keeps the
  rest. `set_state` with `merge: true` changes some keys of the state.
- Put several changes in one call with `ops`.
- `home_read` with `history: true` lists versions; `restore` with a version
  brings back an old design and keeps the current data.
- After a change, tell the user in one short sentence what is on Home now.
