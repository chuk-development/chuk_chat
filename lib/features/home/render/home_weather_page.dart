// lib/features/home/render/home_weather_page.dart
//
// The page side of the built-in weather widget (docs/HOME_HTML.md §9): its
// markup, CSS and JS. The page draws no pixels: the app sends one picture
// per hour (home_weather_view.dart) as the widget's state, and this script
// swaps them. Pure Dart, no Flutter.
//
// One picture pixel is `--u`, 1/160 of the widget's width.

const String kHomeWeatherHtml =
    '<div class="hw-stage"><div class="hw-pic"></div>'
    '<div class="hw-text"><div class="hw-place"></div>'
    '<div class="hw-sub"></div></div>'
    '<div class="hw-temp" role="img"></div>'
    '<div class="hw-chart" role="slider" tabindex="0" aria-valuemin="0" '
    'aria-valuemax="23"><div class="hw-hour"></div>'
    '<div class="hw-axis"></div></div></div>'
    '<div class="hw-empty"><b></b><span></span></div>';

const String kHomeWeatherCss = '''
.w[data-builtin=weather]{--u:.625cqw;container-type:inline-size;position:relative;overflow:hidden}
.w[data-builtin=weather].hw-on{padding:0;background:var(--hw-ground);color:var(--hw-text)}
.hw-stage{display:none;position:relative}
.hw-on .hw-stage{display:block}
.hw-on .hw-empty{display:none}
.hw-empty b{display:block;font-size:15px;font-weight:600}
.hw-empty span{color:var(--muted);font-size:13px}
.hw-pic{width:100%;aspect-ratio:var(--hw-ratio)}
.hw-pic img,.hw-temp img{display:block;width:100%;height:auto;image-rendering:pixelated;-webkit-user-drag:none;pointer-events:none}
.hw-text{position:absolute;left:calc(11*var(--u));top:calc(8.5*var(--u));right:calc((var(--hw-tw) + 13)*var(--u));font-weight:500}
.hw-place,.hw-sub{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.hw-place{font-size:max(15px,calc(6.9*var(--u)));line-height:1.15;letter-spacing:-.2px}
.hw-sub{font-size:max(12px,calc(4.9*var(--u)));line-height:1.25;margin-top:calc(.9*var(--u));opacity:.92}
.hw-temp{position:absolute;right:calc(9.5*var(--u));top:calc(8*var(--u));width:calc(var(--hw-tw)*var(--u))}
.hw-chart{display:none;position:absolute;left:0;right:0;top:calc(126*var(--u));bottom:0;touch-action:pan-y;cursor:pointer;outline:0;font-weight:500;line-height:1}
.hw-bars .hw-chart{display:block}
.hw-hour,.hw-axis span{position:absolute;transform:translateX(-50%);white-space:nowrap}
.hw-hour{top:calc(1*var(--u));font-size:max(11px,calc(4.9*var(--u)))}
.hw-chart:focus-visible .hw-hour{text-decoration:underline}
.hw-axis span{top:calc(31.2*var(--u));font-size:max(9.5px,calc(4.3*var(--u)));color:var(--hw-axis)}
.w[data-builtin=weather][data-size=half] .hw-text{left:calc(10*var(--u));right:calc(8*var(--u));top:calc(8*var(--u));text-shadow:1px 1px 0 var(--hw-shadow)}
.w[data-builtin=weather][data-size=half] .hw-sub{font-size:max(11px,calc(4.9*var(--u)))}
.w[data-builtin=weather][data-size=half] .hw-temp{top:auto;bottom:calc(42*var(--u))}
.w[data-builtin=weather][data-size=half] .hw-chart{display:none}
''';

const String kHomeWeatherJs = r'''
const $ = s => w.el.querySelector(s);
const stage = $('.hw-stage'), chart = $('.hw-chart');
let v = {}, pics = [], sel = null;
const image = src => {
  if (!src) return null;
  const i = new Image();
  i.decoding = 'sync'; i.alt = ''; i.draggable = false; i.src = src;
  return i;
};
// The slot of the current hour: slot 0 is the hour the data was loaded.
const hours = () => (chuk.now().getTime() - v.base) / 3600000;
const nowSlot = () => Math.max(0, Math.min(v.slots.length - 1, Math.floor(hours())));
function asOf() {
  const at = new Date(v.at), far = hours() >= 20;
  let t;
  try {
    t = at.toLocaleString(chuk.locale, Object.assign({hour: 'numeric', minute: '2-digit', hour12: v.h12},
      far ? {day: 'numeric', month: 'short'} : {}));
  } catch (_) { t = at.toLocaleString(); }
  return v.as_of.replace('{time}', t);
}
function draw() {
  const on = !!(v.slots && v.slots.length);
  w.el.classList.toggle('hw-on', on);
  $('.hw-empty b').textContent = v.place || '';
  $('.hw-empty span').textContent = v.note || '';
  if (!on) return;
  const now = nowSlot(), i = sel == null ? now : sel, s = v.slots[i];
  const st = w.el.style;
  w.el.classList.toggle('hw-bars', !!v.bars);
  st.setProperty('--hw-ratio', '160/' + v.rows);
  st.setProperty('--hw-ground', s.ground);
  st.setProperty('--hw-text', s.text);
  st.setProperty('--hw-axis', s.axis);
  st.setProperty('--hw-shadow', s.shadow);
  st.setProperty('--hw-tw', s.temp_w);
  // The other hours arrive a moment after the first: keep the old picture.
  if (pics[i].pic) $('.hw-pic').replaceChildren(pics[i].pic);
  if (pics[i].temp) $('.hw-temp').replaceChildren(pics[i].temp);
  $('.hw-temp').setAttribute('aria-label', s.temp);
  $('.hw-place').textContent = v.place;
  $('.hw-sub').textContent = sel == null && hours() >= 3 ? asOf() : s.condition;
  const x = k => 'calc(' + (13.5 + k * 5.75) + '*var(--u))';
  const hour = i === now ? v.now : s.hour;
  $('.hw-hour').textContent = hour;
  $('.hw-hour').style.left = x(i);
  chart.setAttribute('aria-label', v.place);
  chart.setAttribute('aria-valuenow', i);
  chart.setAttribute('aria-valuetext', hour + ', ' + s.temp + ', ' + s.condition);
  $('.hw-axis').replaceChildren(...v.slots.flatMap((q, k) => {
    if (!q.axis_label) return [];
    const e = document.createElement('span');
    e.textContent = q.axis_label; e.style.left = x(k);
    return [e];
  }));
}
function set(next) {
  if (next.base !== v.base) sel = null;
  v = next;
  pics = (v.slots || []).map(s => ({pic: image(s.pic), temp: image(s.temp_pic)}));
  draw();
}
const pick = i => {
  i = Math.max(0, Math.min(23, i));
  sel = i === nowSlot() ? null : i;
  draw();
};
const at = e => {
  const r = stage.getBoundingClientRect();
  pick(Math.round(((e.clientX - r.left) / r.width * 160 - 13.5) / 5.75));
};
let drag = false;
chart.onpointerdown = e => {
  drag = true;
  try { chart.setPointerCapture(e.pointerId); } catch (_) {}
  at(e);
};
chart.onpointermove = e => { if (drag) at(e); };
chart.onpointerup = chart.onpointercancel = () => { drag = false; };
chart.onkeydown = e => {
  const d = {ArrowLeft: -1, ArrowRight: 1}[e.key];
  if (!d) return;
  e.preventDefault();
  pick((sel == null ? nowSlot() : sel) + d);
};
// The hour moves on while Home stays open.
setInterval(() => { if (v.slots && !drag) draw(); }, 60000);
w.onState(set);
set(w.state);
''';
