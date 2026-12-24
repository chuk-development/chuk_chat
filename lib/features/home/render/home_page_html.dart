// lib/features/home/render/home_page_html.dart
//
// Builds the Home page from the document (docs/HOME_HTML.md §4), and the
// wrapper page around it. Pure Dart, so tests check it directly.
//
// The page runs inside the artifact sandbox (artifact_wrapper.dart): an
// `<iframe sandbox="allow-scripts">` with a CSP that allows no network. It
// talks to the app only by `parent.postMessage`; the wrapper forwards the
// message to the app's loopback server, the one place that may reach it.

import 'dart:convert';

import 'package:chuk_chat/features/artifacts/html/artifact_wrapper.dart';
import 'package:chuk_chat/features/artifacts/preview/artifact_libs.dart';
import 'package:chuk_chat/features/home/models/home_document.dart';
import 'package:chuk_chat/features/home/render/home_templates.dart';
import 'package:chuk_chat/features/home/render/home_weather_page.dart';

/// The colours and words the page gets from the app.
class HomeTheme {
  const HomeTheme({
    required this.dark,
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.text,
    required this.muted,
    required this.accent,
    required this.onAccent,
    required this.outline,
    required this.good,
    required this.warn,
    required this.bad,
    this.locale = 'en',
    this.greetings = const <String>[
      'Good morning',
      'Good afternoon',
      'Good evening',
      'Good night',
    ],
    this.emptyTitle = 'Your Home is empty',
    this.emptyBody = '',
  });

  final bool dark;

  /// CSS colours, `#rrggbb` or `rgba(...)`.
  final String bg;
  final String surface;
  final String surface2;
  final String text;
  final String muted;
  final String accent;
  final String onAccent;
  final String outline;
  final String good;
  final String warn;
  final String bad;
  final String locale;

  /// Morning, afternoon, evening, night.
  final List<String> greetings;
  final String emptyTitle;
  final String emptyBody;

  static const HomeTheme light = HomeTheme(
    dark: false,
    bg: '#f7f5f2',
    surface: '#ffffff',
    surface2: '#ece8e3',
    text: '#1c1b1a',
    muted: '#6b6763',
    accent: '#3b5bdb',
    onAccent: '#ffffff',
    outline: '#d6d1cb',
    good: '#2f9e44',
    warn: '#e67700',
    bad: '#e03131',
  );

  @override
  bool operator ==(Object other) =>
      other is HomeTheme &&
      other.dark == dark &&
      other.bg == bg &&
      other.surface == surface &&
      other.surface2 == surface2 &&
      other.text == text &&
      other.muted == muted &&
      other.accent == accent &&
      other.onAccent == onAccent &&
      other.outline == outline &&
      other.good == good &&
      other.warn == warn &&
      other.bad == bad &&
      other.locale == locale &&
      other.emptyTitle == emptyTitle &&
      other.emptyBody == emptyBody &&
      other.greetings.join('\n') == greetings.join('\n');

  @override
  int get hashCode => Object.hash(dark, bg, accent, text, locale);
}

/// A JSON value for a `<script>`: `<` is escaped, so no `</script>` or
/// `<!--` can end the script early.
String homeScriptJson(Object? value) =>
    jsonEncode(value)
        .replaceAll('<', r'\u003c')
        .replaceAll('\u2028', r'\u2028')
        .replaceAll('\u2029', r'\u2029');

/// Widget JS for a `<script>`: a `</script` inside it would end the tag.
String _scriptSafe(String js) =>
    js.replaceAll(RegExp('</(script)', caseSensitive: false), r'<\/$1');

/// CSS for a `<style>`: a `</style` inside it would end the tag.
String _styleSafe(String css) =>
    css.replaceAll(RegExp('</(style)', caseSensitive: false), r'<\/$1');

String _baseCss(HomeTheme t) =>
    ''':root{--bg:${t.bg};--surface:${t.surface};--surface-2:${t.surface2};--text:${t.text};--muted:${t.muted};--accent:${t.accent};--on-accent:${t.onAccent};--outline:${t.outline};--good:${t.good};--warn:${t.warn};--bad:${t.bad};--radius:22px;--gap:12px;--font:system-ui,-apple-system,"Segoe UI",Roboto,"Noto Sans",sans-serif;color-scheme:${t.dark ? 'dark' : 'light'}}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
html{background:var(--bg)}
body{margin:0;background:var(--bg);color:var(--text);font:15px/1.4 var(--font);-webkit-font-smoothing:antialiased;overscroll-behavior:none;-webkit-user-select:none;user-select:none}
.home{max-width:1120px;margin:0 auto;padding:8px 16px 32px}
.home-header{padding:4px 4px 20px}
.home-greet{color:var(--muted);font-weight:500;font-size:14px}
.home-date{margin:2px 0 0;font-size:24px;font-weight:700;letter-spacing:-.4px;line-height:1.15}
.home-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:var(--gap)}
@media (min-width:720px){.home-grid{grid-template-columns:repeat(4,minmax(0,1fr))}.w[data-size=full]{grid-column:span 2}}
.w{background:var(--surface);border-radius:var(--radius);padding:16px;min-width:0}
.w[data-size=full]{grid-column:1/-1}
@media (min-width:720px){.w[data-size=full]{grid-column:span 2}}
button{font:inherit;font-weight:600;border:0;border-radius:99px;padding:9px 14px;background:var(--surface-2);color:var(--text);cursor:pointer;transition:transform .08s,background .15s}
button:active{transform:scale(.96)}
button.primary{background:var(--accent);color:var(--on-accent)}
input,textarea,select{font:inherit;color:var(--text);background:var(--surface-2);border:1px solid var(--outline);border-radius:12px;padding:8px 10px}
a{color:var(--accent)}
.home-empty{background:var(--surface);border-radius:28px;padding:24px 20px}
.home-empty h2{margin:0 0 6px;font-size:20px}
.home-empty p{margin:0;color:var(--muted)}
''';

String _defaultHeader(HomeTheme t) {
  final String greetings = homeScriptJson(t.greetings);
  final String locale = homeScriptJson(t.locale);
  return '<header class="home-header"><div class="home-greet"></div>'
      '<h1 class="home-date"></h1></header>'
      '<script>(()=>{const g=$greetings;const d=chuk.now();const h=d.getHours();'
      'document.querySelector(".home-greet").textContent='
      'g[h>=5&&h<12?0:h>=12&&h<18?1:h>=18&&h<23?2:3];'
      'let s;try{s=d.toLocaleDateString($locale,{weekday:"long",month:"long",day:"numeric"});}'
      'catch(_){s=d.toDateString();}'
      'document.querySelector(".home-date").textContent=s;})();</script>';
}

/// The page script: the `chuk` object (§4). [states] are the widget states.
String homeBridgeScript({
  required Map<String, Map<String, dynamic>> states,
  required String device,
  required bool dark,
  required String locale,
}) =>
    '''<script>
(() => {
  const states = ${homeScriptJson(states)};
  const send = m => {
    try {
      const s = JSON.stringify(m);
      if (s.length <= 65536) parent.postMessage(s, '*');
    } catch (_) {}
  };
  const clone = v => v == null ? {} : JSON.parse(JSON.stringify(v));
  const widgets = {};
  function make(id) {
    const el = document.querySelector('section.w[data-id="' + id + '"]');
    const listeners = [];
    return {
      id, el,
      get state() { return clone(states[id]); },
      save(next) {
        if (!next || typeof next !== 'object' || Array.isArray(next)) return false;
        states[id] = clone(next);
        send({t: 'state', id, state: states[id]});
        return true;
      },
      onState(fn) { if (typeof fn === 'function') listeners.push(fn); },
      _emit() {
        for (const fn of listeners) {
          try { fn(clone(states[id])); } catch (e) { console.error(e); }
        }
      },
    };
  }
  const chuk = Object.freeze({
    device: ${homeScriptJson(device)},
    dark: $dark,
    locale: ${homeScriptJson(locale)},
    now: () => new Date(),
    widget(id) { id = String(id); return widgets[id] || (widgets[id] = make(id)); },
    update(id, state) { return chuk.widget(id).save(state); },
    ask(prompt) {
      const p = String(prompt == null ? '' : prompt).slice(0, 4000);
      if (p.trim()) send({t: 'ask', prompt: p});
    },
    _run(id, fn) {
      try { fn(chuk.widget(id)); } catch (e) { console.error('widget ' + id, e); }
    },
  });
  Object.defineProperty(window, 'chuk', {value: chuk, writable: false});
  addEventListener('message', e => {
    if (e.source !== parent || typeof e.data !== 'string' || e.data.length > 600000) return;
    let m;
    try { m = JSON.parse(e.data); } catch (_) { return; }
    if (m && m.t === 'state' && m.states && typeof m.states === 'object') {
      for (const id of Object.keys(m.states)) {
        states[id] = m.states[id];
        if (widgets[id]) widgets[id]._emit();
      }
    } else if (m && m.t === 'scroll' && typeof m.y === 'number') {
      scrollTo(0, m.y);
    }
  });
  let timer = 0;
  addEventListener('scroll', () => {
    clearTimeout(timer);
    timer = setTimeout(() => send({t: 'scroll', y: Math.round(scrollY)}), 80);
  }, {passive: true});
})();
</script>''';

/// The Home page for [doc] (the inner page, before the CSP goes in).
/// [device] is `phone` or `desktop`. [stateOf] gives the state the page sees
/// (a built-in widget gets its view, §9); null: the stored one.
String buildHomePage(
  HomeDocument doc, {
  required HomeTheme theme,
  required String device,
  Map<String, dynamic> Function(HomeWidget w)? stateOf,
}) {
  final StringBuffer b = StringBuffer()
    ..write('<!doctype html><html lang="${homeEscape(theme.locale)}"><head>')
    ..write('<meta charset="utf-8">')
    ..write(
      '<meta name="viewport" content="width=device-width, initial-scale=1, '
      'maximum-scale=1, user-scalable=no">',
    )
    ..write('<style>${_baseCss(theme)}</style>');
  if (doc.widgets.any((HomeWidget w) => w.isWeather)) {
    b.write('<style>$kHomeWeatherCss</style>');
  }
  for (final HomeWidget w in doc.widgets) {
    if (w.css.isNotEmpty) {
      b.write(
        '<style data-for="${homeEscape(w.id)}">${_styleSafe(w.css)}</style>',
      );
    }
  }
  if (doc.css.isNotEmpty) b.write('<style>${_styleSafe(doc.css)}</style>');
  b
    ..write('</head><body class="$device ${theme.dark ? 'dark' : 'light'}">')
    ..write(
      homeBridgeScript(
        states: <String, Map<String, dynamic>>{
          for (final HomeWidget w in doc.widgets)
            w.id: stateOf?.call(w) ?? w.state,
        },
        device: device,
        dark: theme.dark,
        locale: theme.locale,
      ),
    )
    ..write('<div class="home">')
    ..write(doc.header ?? _defaultHeader(theme));
  if (doc.widgets.isEmpty && doc.header == null && doc.css.isEmpty) {
    b.write(
      '<div class="home-empty"><h2>${homeEscape(theme.emptyTitle)}</h2>'
      '<p>${homeEscape(theme.emptyBody)}</p></div>',
    );
  }
  b.write('<main class="home-grid">');
  for (final HomeWidget w in doc.widgets) {
    b.write(
      '<section class="w" data-id="${homeEscape(w.id)}" '
      'data-size="${w.size.name}"${w.isWeather ? ' data-builtin="weather"' : ''}>'
      '${w.isWeather ? kHomeWeatherHtml : w.html}</section>',
    );
  }
  b.write('</main></div>');
  for (final HomeWidget w in doc.widgets) {
    final String js = w.isWeather ? kHomeWeatherJs : w.js;
    if (js.trim().isEmpty) continue;
    b.write(
      '<script>chuk._run(${homeScriptJson(w.id)},function(w){\n'
      '${_scriptSafe(js)}\n});</script>',
    );
  }
  b.write('</body></html>');
  return b.toString();
}

/// The CSP of the Home wrapper: the artifact policy, except that the
/// wrapper may reach [channelBase] (its own channel on the loopback server).
/// The page inherits it, but its own CSP (connect-src 'none') stays on top.
String homeWrapperCsp({
  required String libSource,
  required String channelBase,
  bool forHeader = false,
}) => artifactCsp(
  libSource: libSource,
  forHeader: forHeader,
).replaceFirst("connect-src 'none'", 'connect-src $channelBase');

/// The page ready for the frame: library URLs point at the app, and the
/// artifact CSP (no network) is in its head.
String homeFramePage(String page, {required String libBase}) => injectCspMeta(
  rewriteLibraryUrls(page, libBase),
  artifactCsp(libSource: libBase),
);

/// The wrapper around the first [framePage]. [channelBase] is the channel
/// URL prefix (ends with `/`). [background] is the CSS colour it shows
/// before the frame paints.
String buildHomeWrapper({
  required String framePage,
  required String libBase,
  required String channelBase,
  required String background,
}) {
  final String csp = homeWrapperCsp(
    libSource: libBase,
    channelBase: channelBase,
  );
  final String bg = background.replaceAll(RegExp(r'[^#a-zA-Z0-9(),.% ]'), '');
  return '<!doctype html>\n'
      '<html><head><meta charset="utf-8">\n'
      '<meta name="viewport" content="width=device-width, initial-scale=1, '
      'maximum-scale=1, user-scalable=no">\n'
      '<meta http-equiv="Content-Security-Policy" '
      'content="${escapeHtmlAttribute(csp)}">\n'
      '<meta name="referrer" content="no-referrer">\n'
      '<title>Home</title>\n'
      '<style>html,body{margin:0;padding:0;width:100%;height:100%;'
      'overflow:hidden;background:$bg}'
      'iframe{position:absolute;inset:0;display:block;border:0;width:100%;'
      'height:100%;background:$bg}iframe.next{visibility:hidden}</style>\n'
      '</head><body>'
      '<iframe sandbox="allow-scripts" referrerpolicy="no-referrer" '
      'title="Home" srcdoc="${escapeHtmlAttribute(framePage)}"></iframe>'
      '<script>${homeWrapperScript(channelBase)}</script>'
      '</body></html>\n';
}

/// The wrapper's script: forwards the frame's messages to the channel and
/// the channel's events to the frame; swaps in a new page without a flash.
String homeWrapperScript(String channelBase) =>
    '''
(() => {
  const base = ${homeScriptJson(channelBase)};
  let frame = document.querySelector('iframe');
  let pending = null;
  let y = 0;
  let seq = 0;
  const post = (f, m) => {
    try { f.contentWindow.postMessage(JSON.stringify(m), '*'); } catch (_) {}
  };
  addEventListener('message', e => {
    const own = (frame && e.source === frame.contentWindow) ||
        (pending && e.source === pending.contentWindow);
    if (!own || typeof e.data !== 'string' || e.data.length > 65536) return;
    let m;
    try { m = JSON.parse(e.data); } catch (_) { return; }
    if (!m || typeof m !== 'object') return;
    if (m.t === 'scroll') { if (typeof m.y === 'number') y = m.y; return; }
    fetch(base + 'msg', {method: 'POST', body: e.data, cache: 'no-store',
      headers: {'Content-Type': 'text/plain'}}).catch(() => {});
  });
  const frames = () => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)));
  async function swap(rev) {
    const r = await fetch(base + 'page?rev=' + rev, {cache: 'no-store'});
    if (!r.ok) return;
    const html = await r.text();
    const next = document.createElement('iframe');
    next.setAttribute('sandbox', 'allow-scripts');
    next.setAttribute('referrerpolicy', 'no-referrer');
    next.title = 'Home';
    next.className = 'next';
    pending = next;
    await new Promise(done => {
      next.onload = done;
      next.srcdoc = html;
      document.body.appendChild(next);
    });
    post(next, {t: 'scroll', y});
    await frames();
    next.className = '';
    const old = frame;
    frame = next;
    pending = null;
    old.remove();
  }
  async function poll() {
    for (;;) {
      try {
        const r = await fetch(base + 'events?since=' + seq, {cache: 'no-store'});
        if (r.status === 404) return;
        const list = await r.json();
        for (const ev of list) {
          seq = ev.seq;
          if (ev.t === 'swap') await swap(ev.seq);
          else if (ev.t === 'state') post(frame, {t: 'state', states: ev.states});
        }
      } catch (_) {
        await new Promise(r => setTimeout(r, 1000));
      }
    }
  }
  poll();
})();''';
