#!/usr/bin/env python3
"""Episode 20 "business-idea" ("Who holds the key?", wave 2): the spec and the scene code.

Story (SERIES-PRIVACY.md, Wave 2 row 20, shared s01-s07 pattern):
  s01  canvas hook: a napkin sketch of the idea, a sticky "don't tell anyone yet."
  s02  card: the situation in one line.
  s03a the real workspace "Side project", Settings tab: the instructions are typed and saved.
  s03b the real composer: the prompt is typed and sent.  s03c the answer streams.
  s04  card: "So who has all this now?"
  s05  server view: the projects row (placeholder + NULLs + encrypted_meta), then the opened
       envelope (real ciphertext of name, description and instructions).
  s06  brown block: "Who holds the key?" "You." + the claim line.
  s07  end card.
Claim (PRIVACY_CLAIMS.md, Workspaces and memory, may say): your instructions, file names, file
text and memory are encrypted on your device before they are stored. Not said: "everything
is encrypted" (ids and timestamps are plain), "nobody reads it", "end-to-end".

Builds both formats from one spec:
  ../chuk-20-business-idea/            16:9 1920x1080 (X post)
  ../chuk-20-business-idea-vertical/   9:16 1080x1920 (Reel, re-laid out, not cropped)
Run (once): python3 _work/make_assets.py   then: python3 _work/episode.py
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
PROJ = HERE.parent
VIDEOS = PROJ.parent
sys.path.insert(0, str(VIDEOS / "_lib"))
sys.path.insert(0, str(HERE))

from chukvid import LANDSCAPE, VERTICAL, Episode, beats, scenes, ui  # noqa: E402
from chukvid.cipher import mask_uuid_short  # noqa: E402
from chukvid.core import cursor, esc, hi  # noqa: E402
import pieces  # noqa: E402
from story import ANSWER, PROMPT, WS_DESC, WS_NAME, WS_PROMPT  # noqa: E402

MUSIC = VIDEOS.parent / "_shared/music/s1-summer-bells-45s.wav"
DUR = 45.0
C = json.loads((HERE / "cipher.json").read_text())
WS_ROWS = C["workspaces"]
STEPS = [("h-bulb", "User wants honest feedback on a dog-walking app idea.", None)]
CPS = 18
HINT_PROMPT = ("e.g., You are a senior developer helping with a Flutter workspace. "
               "Use Dart best practices...")                       # workspace_detail_page.dart

# ------------------------------------------------------------------ cuts on the beat grid
# s1-summer-bells: 109 BPM, beat 0.55 s; strongest late hit at 34.7 (last beat), then the
# track fades out under the end card. Rough targets, snapped to beats with strength >= 0.4.
#   s01 hook | s02 card | s03a workspace | s03b compose | s03c answer | s04 card | s05 server | s06 block | s07 end
TARGETS = [4.1, 6.6, 11.0, 15.9, 21.5, 23.7, 28.65, 34.7]


def build(fmt, folder):
    ep = Episode(folder, fmt, DUR, MUSIC, extra_css=ui.ALL_CSS + pieces.CSS + EP_CSS)
    ep.asset(HERE / "gen/lock-emoji.ttf", "fonts/lock-emoji.ttf")
    ep.write()                                   # scaffold first: `beats` needs the music in place
    grid = beats.ensure(folder)
    cut = beats.cuts(TARGETS, grid, DUR, strong=0.4)
    print("cuts", [round(c, 3) for c in cut])
    v = fmt.vertical
    cs = 1.3 if v else 1.0                       # cursor scale

    s01_hook(ep, cut[0], cut[1], v)
    scenes.card(ep, "s02", cut[1], cut[2], ["The idea is", "still a secret."] if v else ["The idea is still a secret."])
    s03_workspace(ep, cut[2], cut[3], v, cs)
    s03_compose(ep, cut[3], cut[4], v, cs)
    s03_answer(ep, cut[4], cut[5], v)
    scenes.card(ep, "s04", cut[5], cut[6], ["So who has", "all this now?"] if v else ["So who has all this now?"])
    s05_server(ep, cut[6], cut[7], v, cs)
    s06_block(ep, cut[7], cut[8], v)
    scenes.end_card(ep, "s07", cut[8], DUR)
    ep.write()
    ep.report()
    return ep


EP_CSS = """
.wrapf .a-field { white-space: normal; }
"""


def serif_lines(cid, lines, top, size, color="@INK@", lh_f=1.1):
    lh = round(size * lh_f)
    return "".join(f'<div class="card-line serif" id="{cid}-l{i}" style="top:{top + i * lh}px;font-size:{size}px;'
                   f'line-height:{lh}px;color:{color}">{esc(t)}</div>' for i, t in enumerate(lines))


# =================================================================== s01 the napkin (hook)
def s01_hook(ep, a, b, v):
    fmt = ep.fmt
    if v:
        nap = pieces.napkin("s01-nap", 110, 340, 860, rot=-2.5)
        stk = pieces.sticky("s01-stk", 620, 1160, 340, ["don't tell", "anyone", "yet."], 56, rot=5)
        origin = (fmt.cx, 880)
    else:
        nap = pieces.napkin("s01-nap", 420, 130, 790, rot=-2.5)
        stk = pieces.sticky("s01-stk", 1290, 520, 360, ["don't tell", "anyone", "yet."], 58, rot=5)
        origin = (fmt.cx, fmt.cy)
    css = f"""
#s01-all {{ transform-origin: {origin[0]:.0f}px {origin[1]:.0f}px; }}
"""
    body = f"""
    <div id="s01-all" class="fill">
      {nap}
      {stk}
    </div>
"""
    # frame 0 is the thumbnail: the napkin with its title is already there, the sketch draws on
    js = f"""
  tl.fromTo('#s01-nap', {{ y: 30 }}, {{ y: 0, duration: 0.8, ease: 'expo.out' }}, 0.0);
  {pieces.draw_js('#s01-nap .nk-dr', 0.2, 0.4, 0.1)}
  {pieces.draw_js('#s01-nap .nk-x', 2.05, 0.4, 0.15)}
  tl.fromTo('#s01-stk', {{ opacity: 0, y: -70, rotation: 12 }}, {{ opacity: 1, y: 0, rotation: 5, duration: 0.6, ease: 'expo.out' }}, 2.6);
  tl.fromTo('#s01-all', {{ scale: 1 }}, {{ scale: 1.035, duration: {b - a:.2f}, ease: 'none' }}, 0);
"""
    ep.add("s01", a, b, css, body, js)


# =================================================================== s03a the workspace gets its instructions
def win_geom(fmt):
    """The app window for the workspace page, in app px inside the zoom box (episode 12)."""
    if fmt.vertical:
        return dict(Z=2.5, left=12, top=112, w=408, h=480)
    return dict(Z=2.2, left=(fmt.W / 2.2 - 800) / 2, top=10, w=800, h=471)


def s03_workspace(ep, a, b, v, cs):
    fmt = ep.fmt
    g = win_geom(fmt)
    Z = g["Z"]
    scroll = 320
    sub = 33.6 if v else 16.8                    # the card subtitle wraps to two lines at 408 px
    field_top = -242 + 338 + 16 + 20 + 21 + 4 + sub + 12          # page px
    save_cy = field_top + 176 + 20 + 16 + 24
    page = pieces.workspace_page("s03-w", g["w"], g["h"], scroll, WS_NAME, WS_DESC, 3, 2, "3m ago", HINT_PROMPT)
    inner = f'<div id="s03-win" class="a-win" style="left:{g["left"]:.2f}px;top:{g["top"]}px;width:{g["w"]}px;height:{g["h"]}px">{page}</div>'

    def vid(x, y):
        return ((g["left"] + x) * Z, (g["top"] + y) * Z)
    field = vid(16 + 20 + 20 + 8, field_top + 30)
    save = vid(g["w"] / 2 + (120 if v else 170), save_cy)
    css = f"""
#s03-cam {{ transform-origin: {fmt.cx}px {fmt.H * 0.45:.0f}px; }}
"""
    body = f"""
    <div id="s03-cam" class="fill">
      {ui.appz('s03-z', fmt, Z, inner)}
      {cursor('s03-cur', cs)}
    </div>
"""
    t_click = 0.8
    t_type = 1.05
    t_end = t_type + len(WS_PROMPT) / CPS
    js = f"""
  tl.fromTo('#s03-z', {{ opacity: 0, y: 30 }}, {{ opacity: 1, y: 0, duration: 0.45, ease: 'expo.out' }}, 0);
  tl.fromTo('#s03-cur', {{ x: {fmt.W - 160}, y: {fmt.H + 60} }}, {{ x: {field[0]:.0f}, y: {field[1]:.0f}, duration: 0.6, ease: 'power2.inOut' }}, 0.1);
  hfShape(tl, '#s03-cur', 0.6, 'ibeam');
  hfClick(tl, '#s03-cur', {t_click}, 'ibeam');
  tl.to('#s03-w-ring', {{ opacity: 1, duration: 0.08 }}, {t_click + 0.05});
  tl.set('#s03-w-caret0', {{ opacity: 1 }}, {t_click + 0.08});
  // first key: the hint goes, Save Changes appears (_hasSettingsChanges)
  tl.set('#s03-w-caret0', {{ opacity: 0 }}, {t_type});
  tl.set('#s03-w-ph', {{ display: 'none' }}, {t_type});
  tl.set('#s03-w-typed', {{ display: 'inline' }}, {t_type});
  tl.set('#s03-w-caret', {{ opacity: 1 }}, {t_type});
  tl.set('#s03-w-save', {{ opacity: 1 }}, {t_type + 1 / CPS:.3f});
  hfShape(tl, '#s03-cur', {t_type + 0.05}, 'arrow');
  tl.to('#s03-cur', {{ x: {field[0] + 120:.0f}, y: {field[1] + 260:.0f}, duration: 0.6, ease: 'power2.out' }}, {t_type + 0.05});
  var e = hfType(tl, document.getElementById('s03-w-typed'), {WS_PROMPT!r}, {t_type}, {CPS});
  tl.to('#s03-cur', {{ x: {save[0]:.0f}, y: {save[1]:.0f}, duration: 0.45, ease: 'power2.inOut' }}, e + 0.08);
  hfShape(tl, '#s03-cur', e + 0.5, 'hand');
  hfClick(tl, '#s03-cur', e + 0.62, 'hand');
  tl.to('#s03-w-save', {{ scale: 0.97, backgroundColor: '{pieces.WS_DOWN}', duration: 0.08 }}, e + 0.62);
  tl.to('#s03-w-save', {{ scale: 1, backgroundColor: '{pieces.WS}', duration: 0.12 }}, e + 0.7);
  tl.set('#s03-w-save', {{ opacity: 0 }}, e + 0.86);
  tl.fromTo('#s03-cam', {{ scale: 1 }}, {{ scale: {1.03 if v else 1.025}, duration: {b - a - 0.3:.2f}, ease: 'power1.inOut' }}, 0.3);
"""
    assert t_end + 1.0 < b - a, (t_end, b - a)
    ep.add("s03a", a, b, css, body, js)


# =================================================================== s03b the prompt is typed and sent
def s03_compose(ep, a, b, v, cs):
    fmt = ep.fmt
    if v:
        Z = 1.9
        win = dict(left=24, top=250, w=520, h=430)   # app px inside the zoom box
        cw = 460
    else:
        Z = 2.0
        win = dict(left=100, top=70, w=760, h=400)
        cw = 608                                     # centredInputWidth = 760 * 0.8 (chat_ui_desktop.dart)
    cl = win["left"] + (win["w"] - cw) / 2
    comp_bottom_y = win["top"] + win["h"] - 44
    bottom = fmt.H / Z - comp_bottom_y
    comp_top = comp_bottom_y - 135
    field = ((cl + 2 + 14 + 6) * Z, (comp_top + 2 + 14 + 14) * Z)
    send_x = (cl + cw - 2 - 14 - 22) * Z             # y is read from the page (the field grows)
    inner = f"""
        <div id="s03b-win" class="a-win" style="left:{win['left']}px;top:{win['top']}px;width:{win['w']}px;height:{win['h']}px"></div>
        {ui.composer('s03b', cw, cl, bottom=bottom)}
        {ui.disclaimer('s03b-disc', comp_bottom_y + 8)}
"""
    focus = (field[0] + 120, field[1])
    css = f"""
#s03b-cam {{ transform-origin: {focus[0]:.0f}px {focus[1]:.0f}px; }}
#s03b-comp {{ z-index: 3; }}
"""
    body = f"""
    <div id="s03b-cam" class="fill wrapf">
      {ui.appz('s03b-z', fmt, Z, inner)}
      {cursor('s03b-cur', cs)}
    </div>
"""
    type_start = 1.15
    type_end = type_start + len(PROMPT) / CPS
    js = f"""
  tl.fromTo('#s03b-z', {{ opacity: 0, y: 24 }}, {{ opacity: 1, y: 0, duration: 0.45, ease: 'expo.out' }}, 0);
  tl.set('#s03b-caret', {{ opacity: 0 }}, 0);
  tl.fromTo('#s03b-cur', {{ x: {field[0] + 300:.0f}, y: {fmt.H + 60} }}, {{ x: {field[0]:.0f}, y: {field[1]:.0f}, duration: 0.65, ease: 'power2.inOut' }}, 0.1);
  hfShape(tl, '#s03b-cur', 0.7, 'ibeam');
  hfClick(tl, '#s03b-cur', 0.85, 'ibeam');
  tl.set('#s03b-caret', {{ opacity: 1 }}, 0.9);
  tl.set('#s03b-ph', {{ display: 'none' }}, {type_start});
  tl.set('#s03b-caret', {{ display: 'none' }}, {type_start});
  tl.set('#s03b-typed', {{ display: 'inline' }}, {type_start});
  tl.set('#s03b-caret2', {{ opacity: 1 }}, {type_start});
  hfShape(tl, '#s03b-cur', {type_start + 0.05}, 'arrow');
  tl.to('#s03b-cur', {{ x: {field[0] + 260:.0f}, y: {field[1] - 140:.0f}, duration: 0.6, ease: 'power2.out' }}, {type_start + 0.05});
  var end = hfType(tl, document.getElementById('s03b-typed'), {PROMPT!r}, {type_start}, {CPS});
  // send: read its position from the page after the full text is laid out (the field may wrap)
  var sendY = (function () {{
    var t = document.getElementById('s03b-typed');
    var spans = t.querySelectorAll('span');
    spans.forEach(function (s) {{ s.style.display = 'inline'; }});
    var r = document.getElementById('s03b-send').getBoundingClientRect();
    var c = document.getElementById('s03b-cam').getBoundingClientRect();
    spans.forEach(function (s) {{ s.style.display = 'none'; }});
    var k = c.width / {fmt.W};
    return (r.top - c.top + r.height / 2) / k;
  }})();
  tl.to('#s03b-cur', {{ x: {send_x:.0f}, y: sendY, duration: 0.4, ease: 'power2.inOut' }}, end + 0.06);
  hfShape(tl, '#s03b-cur', end + 0.42, 'hand');
  tl.to('#s03b-send', {{ backgroundColor: '#C9684A', duration: 0.1 }}, end + 0.42);
  hfClick(tl, '#s03b-cur', end + 0.52, 'hand');
  tl.to('#s03b-send', {{ scale: 0.9, duration: 0.08 }}, end + 0.52);
  tl.to('#s03b-send', {{ scale: 1, backgroundColor: '@ACC@', duration: 0.14 }}, end + 0.6);
  tl.set('#s03b-typed', {{ display: 'none' }}, end + 0.66);
  tl.set('#s03b-ph', {{ display: 'inline' }}, end + 0.66);
  tl.set('#s03b-caret2', {{ opacity: 0 }}, end + 0.66);
  tl.set('#s03b-caret', {{ display: 'block', opacity: 1 }}, end + 0.66);
  tl.fromTo('#s03b-cam', {{ scale: 1 }}, {{ scale: 1.05, duration: {b - a - 0.9:.2f}, ease: 'power1.inOut' }}, 0.9);
"""
    assert type_end + 0.75 < b - a, (type_end, b - a)
    ep.add("s03b", a, b, css, body, js)


# =================================================================== s03c the answer streams
def s03_answer(ep, a, b, v):
    fmt = ep.fmt
    if v:
        Z, colw, win_h = 2.1, 440, 380
    else:
        Z, colw, win_h = 2.15, 728, 290
    W = fmt.W / Z
    cx = (W - colw) / 2
    win_top = round((fmt.H / Z - win_h) / 2)     # the window centred in the frame
    col_top = win_top + 30
    wtl, wend = ui.worked_js("s03c", 0.35, len(STEPS))
    p1_at = wend + 0.2 + len(ANSWER[0].split()) * 0.085 + 0.25
    inner = f"""
        <div id="s03c-win" class="a-win" style="left:{cx - (16 if v else 56):.2f}px;top:{win_top}px;width:{colw + (32 if v else 112)}px;height:{win_h}px"></div>
        <div id="s03c-col" class="a-col" style="left:{cx:.2f}px;top:{col_top}px;width:{colw}px">
          {ui.user_message('s03c-u', PROMPT, wrap=True)}
          {ui.worked('s03c', 3, STEPS)}
          {ui.answer('s03c-ai', ANSWER)}
        </div>
"""
    ox, oy = fmt.cx, fmt.cy
    css = f"""
#s03c-cam {{ transform-origin: {ox:.0f}px {oy:.0f}px; }}
"""
    body = f"""
    <div id="s03c-cam" class="fill" data-layout-allow-overflow>{ui.appz('s03c-z', fmt, Z, inner)}</div>
"""
    js = f"""
  tl.fromTo('#s03c-z', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.25 }}, 0);
  tl.fromTo('#s03c-u-bub', {{ opacity: 0, y: 50 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  {wtl}
  hfStream(tl, '#s03c-ai-p0', {wend + 0.2:.2f});
  hfStream(tl, '#s03c-ai-p1', {p1_at:.2f});
  tl.fromTo('#s03c-cam', {{ scale: 1 }}, {{ scale: {1.035 if v else 1.04}, duration: {b - a:.2f}, ease: 'power1.inOut' }}, 0);
"""
    end = p1_at + len(ANSWER[1].split()) * 0.085
    print("s03c answer ends at", round(end, 2), "of", round(b - a, 2))
    assert end + 1.0 < b - a, (end, b - a)
    ep.add("s03c", a, b, css, body, js)


# =================================================================== s05 the projects row, then the opened envelope
def big_table_css(cid):
    """08's table editor, type raised to 30 px (16:9 floor for table text), as in episode 12."""
    return f"""
#{cid} .sb-td, #{cid} .sb-th, #{cid} .sb-th span, #{cid} .sb-btn, #{cid} .sb-tag {{ font-size: 30px; }}
#{cid} .sb-th span {{ color: #889096; }}
#{cid} .sb-name {{ font-size: 36px; }}
#{cid} .sb-td {{ font-family: 'ChukMono', 'ChukEmoji', monospace; font-variant-ligatures: none; }}
"""


def viewer_css(cid, v):
    if not v:
        return f"#{cid} .ex-bar, #{cid} .ex-bar .sb-tag, #{cid} .ex-bar span {{ font-size: 30px !important; }}\n"
    return f"""
#{cid} .ex-body {{ font-size: 34px; line-height: 50px; padding: 26px 36px 30px; }}
#{cid} .ex-bar, #{cid} .ex-bar .sb-tag, #{cid} .ex-bar span {{ font-size: 34px !important; }}
#{cid} .ex-bar {{ height: 92px; }}
"""


NUL = '<span class="nul">NULL</span>'
LOCK = '<span class="emo">🔒</span>'


def s05_server(ep, a, b, v, cs):
    fmt = ep.fmt
    me = WS_ROWS[0]
    if v:
        cid = "s05-rp"
        em_show = esc(me["text"][:44 * 3 - 1]) + "…"
        card = pieces.record_panel(cid, "projects", "row " + mask_uuid_short(me["id"]), [
            ("name", "text", LOCK), ("description", "text", NUL), ("custom_system_prompt", "text", NUL),
            ("encrypted_meta", "text", em_show)], 40, 250, 1000, ui.SVG["table"])
        target = (40 + 300, 250 + 92 + 150 * 3 + 22 + 44 + 10 + 60)
        ex = dict(left=40, top=250, width=1000, ct=130)
        lines, ltop, lsize = ["Placeholders", "and ciphertext."], 1180, 100
        sel = ""
        tcss = f"#{cid} .sb-name {{ font-size: 40px; }} #{cid} .sb-tag {{ font-size: 34px; }} #{cid} .sb-bar {{ height: 92px; }}"
    else:
        cid = "s05-tb"
        cols = [("name", "text", 210), ("description", "text", 280), ("custom_system_prompt", "text", 450),
                ("encrypted_meta", "text", 720)]
        rows = [[LOCK, NUL, NUL, esc(r["text"][:44])] for r in WS_ROWS]
        left, top = 97, 250
        card = ui.db_table(cid, "projects", "public", cols, rows, mine=0, left=left, top=top)
        cx = left + 64 + 210 + 280 + 450
        sel = f'<div class="sb-sel" id="s05-sel" style="left:{cx}px;top:{top + 92 + 72}px;width:722px;height:80px"></div>'
        target = (cx + 330, top + 92 + 72 + 46)
        ex = dict(left=160, top=120, width=1600, ct=200)
        lines, ltop, lsize = ["Placeholders and ciphertext."], 800, 96
        tcss = big_table_css(cid)
    more = f"+ {len(me['envelope']['ciphertext']) - ex['ct']:,} more characters"
    # the bar names the row by its id: the database has no readable name for it
    viewer = ui.envelope_viewer("s05-ex", "encrypted_meta", "text", "" if v else "id " + mask_uuid_short(me["id"]),
                                me["envelope"], ex["left"], ex["top"], ex["width"], ct_chars=ex["ct"], more=more, icon="key")
    css = f"""
{tcss}
{viewer_css('s05-ex', v)}
#s05-ex {{ opacity: 0; }}
"""
    body = f"""
    <div id="s05-tw" class="fill">{card}{sel}</div>
    {viewer}
    {serif_lines('s05', lines, ltop, lsize)}
    {cursor('s05-cur', cs)}
"""
    rowsel = f"#{cid}-r0" if not v else f"#{cid}-v3"
    js = f"""
  tl.fromTo('#{cid}', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  tl.fromTo('#{cid} {".sb-tr" if not v else ".rp-f"}', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.25, stagger: 0.07 }}, 0.1);
  tl.fromTo('#s05-cur', {{ x: {fmt.W - 200}, y: {fmt.H + 60} }}, {{ x: {target[0]:.0f}, y: {target[1]:.0f}, duration: 0.8, ease: 'power2.inOut' }}, 0.35);
  tl.to('{rowsel}', {{ backgroundColor: {'"#F1F3F5"' if not v else '"#EEF0F3"'}, duration: 0.15 }}, 1.05);
  hfClick(tl, '#s05-cur', 1.2);
  {"tl.to('#s05-sel', { opacity: 1, duration: 0.08 }, 1.25);" if not v else ""}
  hfClick(tl, '#s05-cur', 1.42);
  tl.to('#s05-cur', {{ x: {fmt.W - 120}, y: {fmt.H + 80}, duration: 0.55, ease: 'power3.in' }}, 1.6);
  tl.to('#s05-tw', {{ opacity: 0, y: -40, duration: 0.3, ease: 'power2.in' }}, 1.6);
  tl.fromTo('#s05-ex', {{ opacity: 0, scale: 0.94, y: 60 }}, {{ opacity: 1, scale: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 1.7);
  tl.fromTo('#s05-ex-b .ex-l', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.18, stagger: 0.07 }}, 1.82);
  tl.fromTo('#s05-ex', {{ y: 0 }}, {{ y: -12, duration: {b - a - 2.3:.2f}, ease: 'none', immediateRender: false }}, 2.3);
  {''.join(f"hfReveal(tl, '#s05-l{i}', {2.45 + i * 0.35:.2f}, 0.08);" for i in range(len(lines)))}
"""
    ep.add("s05", a, b, css, body, js)


# =================================================================== s06 brown block: who holds the key?
def s06_block(ep, a, b, v):
    fmt = ep.fmt
    if v:
        q_lines, q_size, q_top = ["Who holds", "the key?"], 124, 700
        lock, lock_top = 104, 260
        you_size, you_top = 220, 400
        claim = ["Your instructions,", "file names, file text", "and memory are", "encrypted on your device",
                 "before they are stored."]
        c_size, c_lh, c_top = 60, 76, 760
    else:
        q_lines, q_size, q_top = ["Who holds the key?"], 120, 470
        lock, lock_top = 88, 110
        you_size, you_top = 200, 215
        claim = ["Your instructions, file names,", "file text and memory", "are encrypted on your device",
                 "before they are stored."]
        c_size, c_lh, c_top = 62, 78, 520
    q_lh = round(q_size * 1.12)
    qdivs = "".join(f'<div class="card-line serif" id="s06-q{i}" style="top:{q_top + i * q_lh}px;font-size:{q_size}px;line-height:{q_lh}px;color:@CANVAS@">{esc(t)}</div>'
                    for i, t in enumerate(q_lines))
    you_lh = round(you_size * 1.05)
    cdivs = "".join(f'<div class="card-line serif" id="s06-c{i}" style="top:{c_top + i * c_lh}px;font-size:{c_size}px;line-height:{c_lh}px;color:@CANVAS@">{esc(t)}</div>'
                    for i, t in enumerate(claim))
    css = f"""
#s06-bg {{ background: @BROWN@; }}
#s06-all {{ transform-origin: {fmt.cx}px {fmt.cy}px; }}
#s06-lock {{ position: absolute; left: {(fmt.W - lock) / 2:.0f}px; top: {lock_top}px; width: {lock}px; height: {lock}px; border-radius: 50%; background: @CANVAS@; color: @BROWN@; display: flex; align-items: center; justify-content: center; }}
"""
    body = f"""
    <div id="s06-bg" class="fill"></div>
    <div id="s06-all" class="fill">
      <div id="s06-qw" class="fill">{qdivs}</div>
      <div id="s06-lock">{hi('h-lock', lock * 0.58)}</div>
      <div class="card-line serif" id="s06-you" style="top:{you_top}px;font-size:{you_size}px;line-height:{you_lh}px;color:@CANVAS@">You.</div>
      {cdivs}
    </div>
"""
    reveal = "".join(f"hfReveal(tl, '#s06-c{i}', {2.4 + i * 0.3:.2f}, 0.07);\n  " for i in range(len(claim)))
    js = f"""
  tl.fromTo('#s06-all', {{ scale: 1.0 }}, {{ scale: 1.03, duration: {b - a:.2f}, ease: 'none' }}, 0);
  {''.join(f"hfReveal(tl, '#s06-q{i}', {0.15 + i * 0.35:.2f});" for i in range(len(q_lines)))}
  tl.to('#s06-qw', {{ opacity: 0, y: -30, duration: 0.3, ease: 'power2.in' }}, 1.5);
  tl.fromTo('#s06-lock', {{ opacity: 0, y: 30, scale: 0.7 }}, {{ opacity: 1, y: 0, scale: 1, duration: 0.5, ease: 'back.out(1.5)' }}, 1.65);
  tl.fromTo('#s06-you', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 1.8);
  {reveal}
"""
    ep.add("s06", a, b, css, body, js)


if __name__ == "__main__":
    which = sys.argv[1:] or ["16x9", "9x16"]
    if "16x9" in which:
        build(LANDSCAPE, VIDEOS / "chuk-20-business-idea")
    if "9x16" in which:
        build(VERTICAL, VIDEOS / "chuk-20-business-idea-vertical")
