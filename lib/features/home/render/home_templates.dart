// lib/features/home/render/home_templates.dart
//
// Ready-made widgets for Home (docs/HOME_HTML.md §7): the host import uses
// them for the old native types, and they show the model what a widget
// looks like. Each one draws itself from `w.state` and saves taps with
// `w.save(state)`. Plain HTML, CSS and JS, no library.

import 'package:chuk_chat/features/home/models/home_document.dart';

/// Escapes text for HTML content and attributes.
String homeEscape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// Most tracker entries a page keeps; older ones fold into one per day.
const int kHomeTrackerEntries = 300;

const String _trackerCss = '''
.hk-top{display:flex;align-items:center;justify-content:space-between;gap:8px}
.hk-title{font-weight:600;font-size:15px}
.hk-streak{font-size:12px;color:var(--muted)}
.hk-value{margin:10px 0 8px;display:flex;align-items:baseline;gap:6px}
.hk-now{font-size:30px;font-weight:700;letter-spacing:-.5px}
.hk-goal{color:var(--muted);font-size:13px}
.hk-bar{height:8px;border-radius:99px;background:var(--surface-2);overflow:hidden}
.hk-bar i{display:block;height:100%;width:0;background:var(--accent);border-radius:99px;transition:width .25s}
.hk-steps{display:flex;gap:8px;margin-top:12px;flex-wrap:wrap}
.hk-steps button{flex:1;min-width:44px}
''';

const String _trackerJs = r'''
const $ = s => w.el.querySelector(s);
const day = d => new Date(d.getFullYear(), d.getMonth(), d.getDate());
function start(d, period) {
  const x = day(d);
  if (period === 'week') x.setDate(x.getDate() - ((x.getDay() + 6) % 7));
  return x;
}
function next(d, period) {
  const x = new Date(d);
  x.setDate(x.getDate() + (period === 'week' ? 7 : 1));
  return x;
}
function sum(entries, from, to) {
  let t = 0;
  for (const e of entries) {
    const at = new Date(e.at);
    if (at >= from && at < to) t += Number(e.value) || 0;
  }
  return t;
}
function fmt(n) { return Math.round(n * 100) / 100; }
function fold(entries) {
  if (entries.length <= 300) return entries;
  const cut = day(chuk.now()); cut.setDate(cut.getDate() - 14);
  const byDay = new Map(), recent = [];
  for (const e of entries) {
    const at = new Date(e.at);
    if (at >= cut) { recent.push(e); continue; }
    const k = day(at); k.setHours(12);
    const key = k.toISOString();
    byDay.set(key, (byDay.get(key) || 0) + (Number(e.value) || 0));
  }
  const folded = [...byDay].map(([at, value]) => ({at, value}));
  return folded.concat(recent).slice(-300);
}
function draw(st) {
  const period = st.period === 'week' ? 'week' : 'day';
  const goal = Number(st.goal) || 0;
  const entries = Array.isArray(st.entries) ? st.entries : [];
  const from = start(chuk.now(), period);
  const total = sum(entries, from, next(from, period));
  let streak = 0;
  let p = new Date(from);
  if (goal > 0 && total < goal) p.setDate(p.getDate() - (period === 'week' ? 7 : 1));
  while (goal > 0 && streak < 400) {
    if (sum(entries, p, next(p, period)) < goal) break;
    streak++;
    p.setDate(p.getDate() - (period === 'week' ? 7 : 1));
  }
  $('.hk-now').textContent = fmt(total);
  $('.hk-goal').textContent = goal > 0 ? '/ ' + fmt(goal) + ' ' + (st.unit || '') : (st.unit || '');
  $('.hk-bar i').style.width = (goal > 0 ? Math.min(100, total / goal * 100) : 0) + '%';
  $('.hk-streak').textContent = streak > 0 ? streak + (period === 'week' ? ' wk' : ' d') + ' streak' : '';
  const steps = (Array.isArray(st.steps) && st.steps.length ? st.steps : [1, 10, 25]).slice(0, 3);
  const box = $('.hk-steps');
  if (box.dataset.steps !== steps.join(',')) {
    box.dataset.steps = steps.join(',');
    box.textContent = '';
    for (const step of steps) {
      const b = document.createElement('button');
      b.textContent = '+' + step;
      b.onclick = () => {
        const s = w.state;
        s.entries = fold((Array.isArray(s.entries) ? s.entries : [])
          .concat([{at: chuk.now().toISOString(), value: Number(step)}]));
        w.save(s);
        draw(s);
      };
      box.appendChild(b);
    }
  }
}
w.onState(draw);
draw(w.state);
''';

const String _checklistCss = '''
.hk-list{list-style:none;margin:8px 0 0;padding:0;display:flex;flex-direction:column;gap:2px}
.hk-list label{display:flex;gap:10px;align-items:center;padding:6px 2px;cursor:pointer}
.hk-list input{width:20px;height:20px;accent-color:var(--accent);margin:0}
.hk-list .done span{color:var(--muted);text-decoration:line-through}
''';

const String _checklistJs = r'''
const list = w.el.querySelector('.hk-list');
function draw(st) {
  const items = Array.isArray(st.items) ? st.items : [];
  list.textContent = '';
  items.forEach((it, i) => {
    const li = document.createElement('li');
    const label = document.createElement('label');
    if (it.done) label.className = 'done';
    const box = document.createElement('input');
    box.type = 'checkbox';
    box.checked = !!it.done;
    box.onchange = () => {
      const s = w.state;
      s.items[i].done = box.checked;
      w.save(s);
      draw(s);
    };
    const text = document.createElement('span');
    text.textContent = it.text || '';
    label.append(box, text);
    li.appendChild(label);
    list.appendChild(li);
  });
}
w.onState(draw);
draw(w.state);
''';

const String _noteJs = r'''
const body = w.el.querySelector('.hk-note');
const draw = st => { body.textContent = st.text || ''; };
w.onState(draw);
draw(w.state);
''';

const String _metricJs = r'''
const $ = s => w.el.querySelector(s);
function draw(st) {
  $('.hk-now').textContent = st.value == null ? '–' : String(st.value);
  $('.hk-goal').textContent = st.unit || '';
  const d = $('.hk-delta');
  d.textContent = st.delta || '';
  d.style.color = st.tone === 'good' ? 'var(--good)' : st.tone === 'bad' ? 'var(--bad)' : st.tone === 'warn' ? 'var(--warn)' : 'var(--muted)';
  $('.hk-cap').textContent = st.caption || '';
}
w.onState(draw);
draw(w.state);
''';

const String _promptsJs = r'''
const box = w.el.querySelector('.hk-steps');
function draw(st) {
  box.textContent = '';
  for (const it of (Array.isArray(st.items) ? st.items : []).slice(0, 6)) {
    const b = document.createElement('button');
    b.textContent = it.label || it.prompt || '';
    b.onclick = () => chuk.ask(it.prompt || it.label || '');
    box.appendChild(b);
  }
}
w.onState(draw);
draw(w.state);
''';

const String _listJs = r'''
const list = w.el.querySelector('.hk-rows');
function rows(st) {
  if (Array.isArray(st.items)) {
    return st.items.map(it => [it.time || '', it.title || it.text || '', it.place || '']);
  }
  if (st.current) {
    const c = st.current;
    return [[(c.temp != null ? Math.round(c.temp) + '°' : ''), st.place || '', c.condition || '']];
  }
  const spec = st.spec || {};
  const labels = Array.isArray(spec.labels) ? spec.labels : [];
  const data = spec.datasets && spec.datasets[0] && Array.isArray(spec.datasets[0].data) ? spec.datasets[0].data : [];
  return labels.map((l, i) => [String(l), data[i] == null ? '' : String(data[i]), '']);
}
function draw(st) {
  list.textContent = '';
  for (const [a, b, c] of rows(st).slice(0, 30)) {
    const li = document.createElement('li');
    const x = document.createElement('b'); x.textContent = a;
    const y = document.createElement('span'); y.textContent = b;
    const z = document.createElement('small'); z.textContent = c;
    li.append(x, y, z);
    list.appendChild(li);
  }
}
w.onState(draw);
draw(w.state);
''';

const String _listCss = '''
.hk-rows{list-style:none;margin:8px 0 0;padding:0;display:flex;flex-direction:column;gap:6px}
.hk-rows li{display:flex;gap:10px;align-items:baseline}
.hk-rows b{min-width:48px;font-weight:600}
.hk-rows small{color:var(--muted);margin-left:auto}
''';

/// A ready-made widget of [kind]: `tracker`, `checklist`, `note`, `metric`,
/// `prompts`, or anything else as a simple list card.
HomeWidget homeTemplate({
  required String kind,
  required String id,
  required String title,
  required HomeSize size,
  required Map<String, dynamic> state,
  String? source,
}) {
  final String t = homeEscape(title);
  final (String html, String css, String js) = switch (kind) {
    'tracker' => (
      '<div class="hk-top"><span class="hk-title">$t</span>'
          '<span class="hk-streak"></span></div>'
          '<div class="hk-value"><b class="hk-now">0</b>'
          '<span class="hk-goal"></span></div>'
          '<div class="hk-bar"><i></i></div><div class="hk-steps"></div>',
      _trackerCss,
      _trackerJs,
    ),
    'checklist' => (
      '<div class="hk-title">$t</div><ul class="hk-list"></ul>',
      _checklistCss + _trackerCss,
      _checklistJs,
    ),
    'note' => (
      '<div class="hk-title">$t</div>'
          '<div class="hk-note" style="white-space:pre-wrap;margin-top:8px"></div>',
      _trackerCss,
      _noteJs,
    ),
    'metric' => (
      '<div class="hk-title">$t</div><div class="hk-value"><b class="hk-now">'
          '</b><span class="hk-goal"></span></div><div class="hk-delta"></div>'
          '<div class="hk-cap" style="color:var(--muted);font-size:12px"></div>',
      _trackerCss,
      _metricJs,
    ),
    'prompts' => (
      '<div class="hk-title">$t</div><div class="hk-steps"></div>',
      _trackerCss,
      _promptsJs,
    ),
    _ => (
      '<div class="hk-title">$t</div><ul class="hk-rows"></ul>',
      _trackerCss + _listCss,
      _listJs,
    ),
  };
  return HomeWidget(
    id: id,
    title: title.length > kHomeMaxTitle
        ? title.substring(0, kHomeMaxTitle)
        : title,
    size: size,
    html: html,
    css: css,
    js: js,
    state: state,
    source: source,
  );
}
