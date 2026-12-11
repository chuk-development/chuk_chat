#!/usr/bin/env python3
"""Episode 16 "salary" ("Who holds the key?" series): the spec and the episode-only scenes.

Story (SERIES-PRIVACY.md, Wave 2 row 16, shared s01-s07 pattern): notes with numbers and a
crossed-out "ask for more?" -> "The raise talk is on Monday." -> the real composer: the
prompt is typed and sent, the answer streams -> "So who has all this now?" -> the stored
encrypted_chats row, then its opened envelope: ciphertext only -> brown block "Who holds the
key?" / "You." + the claim line -> end card.
Claim (PRIVACY_CLAIMS.md, Chats + Key, may say): chats are encrypted on your device before we
store them; our server stores only ciphertext; your key never leaves your device.
Not said: "nobody can read it", "end-to-end" (the model gets the chat in plain text to answer).

Builds both formats from one spec:
  ../chuk-16-salary/            16:9 1920x1080 (X post)
  ../chuk-16-salary-vertical/   9:16 1080x1920 (Reel, re-laid out, not cropped)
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
from story import ANSWER, PROMPT  # noqa: E402

MUSIC = VIDEOS.parent / "_shared/music/s1-summer-bells-45s.wav"
DUR = 45.0
C = json.loads((HERE / "cipher.json").read_text())
ENV = C["envelope"]
CT = ENV["ciphertext"]
STEPS = [("h-bulb", "User wants to prepare a salary talk with their manager.", None)]
CPS = 18

# ------------------------------------------------------------------ cuts on the beat grid
# s1-summer-bells: 109 BPM, beat 0.55 s; strongest late hit at 34.7, then the track fades
# out under the end card. Rough targets, snapped to the beat grid.
#   s01 hook | s02 card | s03a compose | s03b answer | s04 card | s05 server | s06 block | s07 end
TARGETS = [4.1, 6.9, 13.0, 19.8, 22.0, 28.1, 34.7]


def build(fmt, folder):
    ep = Episode(folder, fmt, DUR, MUSIC, extra_css=ui.ALL_CSS + pieces.CSS + EP_CSS)
    ep.write()                                   # scaffold first: `beats` needs the music in place
    grid = beats.ensure(folder)
    cut = beats.cuts(TARGETS, grid, DUR, strong=0.4)
    v = fmt.vertical
    cs = 1.3 if v else 1.0                       # cursor scale

    s01_hook(ep, cut[0], cut[1], v)
    scenes.card(ep, "s02", cut[1], cut[2], ["The raise talk", "is on Monday."] if v else ["The raise talk is on Monday."])
    s03_compose(ep, cut[2], cut[3], v, cs)
    s03_answer(ep, cut[3], cut[4], v)
    scenes.card(ep, "s04", cut[4], cut[5], ["So who has", "all this now?"] if v else ["So who has all this now?"])
    s05_server(ep, cut[5], cut[6], v, cs)
    s06_block(ep, cut[6], cut[7], v)
    scenes.end_card(ep, "s07", cut[7], DUR)
    ep.write()
    ep.report()
    return ep


EP_CSS = """
.wrapf .a-field { white-space: normal; }
"""


# =================================================================== s01 the mess (hook)
def s01_hook(ep, a, b, v):
    fmt = ep.fmt
    pad_lines = [("now: 52k", False), ("market: 60k", False), ("gap: 8k", False), ("ask for more?", False)]
    if v:
        pad = pieces.notepad("s01-pad", 190, 600, 660, 700, pad_lines, 132, 80, 70, strike_line=3, rot=-2.5)
        stk = pieces.sticky("s01-stk", 610, 250, 320, ["Mon 10:00", "talk with", "my boss"], 50, rot=5)
        slp = pieces.slip("s01-slp", 110, 1240, 840, 150, "I know it's a bad time, but…", 52, rot=-3)
        origin = (fmt.cx, 880)
    else:
        pad = pieces.notepad("s01-pad", 640, 130, 660, 720, pad_lines, 132, 78, 70, strike_line=3, rot=-2)
        stk = pieces.sticky("s01-stk", 1360, 170, 340, ["Mon 10:00", "talk with", "my boss"], 52, rot=5)
        slp = pieces.slip("s01-slp", 140, 780, 760, 150, "I know it's a bad time, but…", 50, rot=-4)
        origin = (fmt.cx, fmt.cy)
    css = f"""
#s01-all {{ transform-origin: {origin[0]:.0f}px {origin[1]:.0f}px; }}
"""
    body = f"""
    <div id="s01-all" class="fill">
      {pad}
      {slp}
      {stk}
    </div>
"""
    js = f"""
  tl.fromTo('#s01-pad', {{ y: 40 }}, {{ y: 0, duration: 0.8, ease: 'expo.out' }}, 0.0);
  tl.fromTo('#s01-stk', {{ opacity: 0, y: -60, rotation: 11 }}, {{ opacity: 1, y: 0, rotation: 5, duration: 0.6, ease: 'expo.out' }}, 0.75);
  tl.fromTo('#s01-slp', {{ opacity: 0, x: -80 }}, {{ opacity: 1, x: 0, duration: 0.6, ease: 'expo.out' }}, 1.2);
  {pieces.strike_js('#s01-slp-x path', 1.9, 0.5)}
  {pieces.strike_js('#s01-pad-x path', 2.45, 0.45)}
  tl.fromTo('#s01-all', {{ scale: 1 }}, {{ scale: 1.035, duration: {b - a:.2f}, ease: 'none' }}, 0);
"""
    ep.add("s01", a, b, css, body, js)


# =================================================================== s03a the prompt is typed and sent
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
    W = fmt.W / Z
    cl = win["left"] + (win["w"] - cw) / 2
    comp_bottom_y = win["top"] + win["h"] - 44
    bottom = fmt.H / Z - comp_bottom_y
    comp_top = comp_bottom_y - 135
    field = ((cl + 2 + 14 + 6) * Z, (comp_top + 2 + 14 + 14) * Z)
    send = ((cl + cw - 2 - 14 - 22) * Z, None)       # y is read from the page (the field grows)
    inner = f"""
        <div id="s03-win" class="a-win" style="left:{win['left']}px;top:{win['top']}px;width:{win['w']}px;height:{win['h']}px"></div>
        {ui.composer('s03', cw, cl, bottom=bottom)}
        {ui.disclaimer('s03-disc', comp_bottom_y + 8)}
"""
    focus = (field[0] + 120, field[1])
    css = f"""
#s03-cam {{ transform-origin: {focus[0]:.0f}px {focus[1]:.0f}px; }}
#s03-comp {{ z-index: 3; }}
"""
    body = f"""
    <div id="s03-cam" class="fill wrapf">
      {ui.appz('s03-z', fmt, Z, inner)}
      {cursor('s03-cur', cs)}
    </div>
"""
    type_start = 1.35
    type_end = type_start + len(PROMPT) / CPS
    js = f"""
  tl.fromTo('#s03-z', {{ opacity: 0, y: 24 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  tl.set('#s03-caret', {{ opacity: 0 }}, 0);
  tl.fromTo('#s03-cur', {{ x: {field[0] + 300:.0f}, y: {fmt.H + 60} }}, {{ x: {field[0]:.0f}, y: {field[1]:.0f}, duration: 0.75, ease: 'power2.inOut' }}, 0.15);
  hfShape(tl, '#s03-cur', 0.8, 'ibeam');
  hfClick(tl, '#s03-cur', 1.0, 'ibeam');
  tl.set('#s03-caret', {{ opacity: 1 }}, 1.05);
  tl.set('#s03-ph', {{ display: 'none' }}, {type_start});
  tl.set('#s03-caret', {{ display: 'none' }}, {type_start});
  tl.set('#s03-typed', {{ display: 'inline' }}, {type_start});
  tl.set('#s03-caret2', {{ opacity: 1 }}, {type_start});
  hfShape(tl, '#s03-cur', {type_start + 0.05}, 'arrow');
  tl.to('#s03-cur', {{ x: {field[0] + 260:.0f}, y: {field[1] - 140:.0f}, duration: 0.6, ease: 'power2.out' }}, {type_start + 0.05});
  var end = hfType(tl, document.getElementById('s03-typed'), {PROMPT!r}, {type_start}, {CPS});
  // send: the button sits 14 + 18 app px below the composer's top edge, which has moved up
  // with the wrapped text; read it from the page after the last character is shown
  var sendY = (function () {{
    var t = document.getElementById('s03-typed');
    var spans = t.querySelectorAll('span');
    spans.forEach(function (s) {{ s.style.display = 'inline'; }});
    var r = document.getElementById('s03-send').getBoundingClientRect();
    var c = document.getElementById('s03-cam').getBoundingClientRect();
    spans.forEach(function (s) {{ s.style.display = 'none'; }});
    var k = c.width / {fmt.W};
    return (r.top - c.top + r.height / 2) / k;
  }})();
  tl.to('#s03-cur', {{ x: {send[0]:.0f}, y: sendY, duration: 0.45, ease: 'power2.inOut' }}, end + 0.08);
  hfShape(tl, '#s03-cur', end + 0.5, 'hand');
  tl.to('#s03-send', {{ backgroundColor: '#C9684A', duration: 0.1 }}, end + 0.5);
  hfClick(tl, '#s03-cur', end + 0.62, 'hand');
  tl.to('#s03-send', {{ scale: 0.9, duration: 0.08 }}, end + 0.62);
  tl.to('#s03-send', {{ scale: 1, backgroundColor: '@ACC@', duration: 0.14 }}, end + 0.7);
  tl.set('#s03-typed', {{ display: 'none' }}, end + 0.76);
  tl.set('#s03-ph', {{ display: 'inline' }}, end + 0.76);
  tl.set('#s03-caret2', {{ opacity: 0 }}, end + 0.76);
  tl.set('#s03-caret', {{ display: 'block', opacity: 1 }}, end + 0.76);
  tl.fromTo('#s03-cam', {{ scale: 1 }}, {{ scale: 1.05, duration: {b - a - 1.0:.2f}, ease: 'power1.inOut' }}, 1.0);
"""
    assert type_end + 0.85 < b - a, (type_end, b - a)
    ep.add("s03a", a, b, css, body, js)


# =================================================================== s03b the answer streams
def s03_answer(ep, a, b, v):
    fmt = ep.fmt
    if v:
        Z, colw, col_top = 2.2, 440, 130
    else:
        Z, colw, col_top = 2.15, 728, 60
    W = fmt.W / Z
    cx = (W - colw) / 2
    win_top = col_top - 30
    win_h = 380 if v else 370
    wtl, wend = ui.worked_js("s03b", 0.6, len(STEPS))
    p1_at = wend + 0.2 + len(ANSWER[0].split()) * 0.085 + 0.25
    inner = f"""
        <div id="s03b-win" class="a-win" style="left:{cx - (16 if v else 56):.2f}px;top:{win_top}px;width:{colw + (32 if v else 112)}px;height:{win_h}px"></div>
        <div id="s03b-col" class="a-col" style="left:{cx:.2f}px;top:{col_top}px;width:{colw}px">
          {ui.user_message('s03b-u', PROMPT, wrap=True)}
          {ui.worked('s03b', 4, STEPS)}
          {ui.answer('s03b-ai', ANSWER)}
        </div>
"""
    ox, oy = fmt.cx, (fmt.cy if v else (win_top + 180) * Z)
    css = f"""
#s03b-cam {{ transform-origin: {ox:.0f}px {oy:.0f}px; }}
"""
    body = f"""
    <div id="s03b-cam" class="fill" data-layout-allow-overflow>{ui.appz('s03b-z', fmt, Z, inner)}</div>
"""
    js = f"""
  tl.fromTo('#s03b-z', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.25 }}, 0);
  tl.fromTo('#s03b-u-bub', {{ opacity: 0, y: 50 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  {wtl}
  hfStream(tl, '#s03b-ai-p0', {wend + 0.2:.2f});
  hfStream(tl, '#s03b-ai-p1', {p1_at:.2f});
  tl.fromTo('#s03b-cam', {{ scale: 1 }}, {{ scale: {1.035 if v else 1.04}, duration: {b - a:.2f}, ease: 'power1.inOut' }}, 0);
"""
    end = p1_at + len(ANSWER[1].split()) * 0.085
    assert end + 0.3 < b - a, (end, b - a)
    ep.add("s03b", a, b, css, body, js)


# =================================================================== s05 the stored row, then the opened envelope
def s05_server(ep, a, b, v, cs):
    fmt = ep.fmt
    rows_src = [(C["row_id"], C["envelope_text"], C["updated_at"])] + [
        (o["id"], o["payload"], o["updated_at"]) for o in C["others"]]
    if v:
        cols = [("id", "uuid", 300), ("encrypted_payload", "text", 634)]
        rows = [[esc(mask_uuid_short(i)), esc(p[:40])] for i, p, _ in rows_src]
        left, top = 40, 640
        cell_x = left + 64 + 300
        ex = dict(left=40, top=250, width=1000)
        lines, ltop, lsize = ["We store only", "ciphertext."], 1170, 100
        right = ""
    else:
        cols = [("id", "uuid", 300), ("user_id", "uuid", 400), ("encrypted_payload", "text", 600), ("updated_at", "timestamptz", 376)]
        uid = mask_uuid_short(C["user_id"])
        rows = [[esc(mask_uuid_short(i)), esc(uid), esc(p[:44]), esc(t)] for i, p, t in rows_src]
        left, top = 98, 230
        cell_x = left + 64 + 300 + 400
        ex = dict(left=160, top=110, width=1600)
        lines, ltop, lsize = ["We store only ciphertext."], 850, 96
        right = "row " + mask_uuid_short(C["row_id"])
    card = ui.db_table("s05-tb", "encrypted_chats", "public", cols, rows, mine=0, left=left, top=top)
    sel_w = cols[-1][2] if v else cols[2][2]
    row_y = top + 92 + 72
    sel = f'<div class="sb-sel" id="s05-sel" style="left:{cell_x}px;top:{row_y}px;width:{sel_w + 2}px;height:80px"></div>'
    viewer = ui.envelope_viewer("s05-ex", "encrypted_payload", "text", right, ENV, ex["left"], ex["top"], ex["width"], icon="key")
    lh = round(lsize * 1.1)
    ldivs = "".join(f'<div class="card-line serif" id="s05-l{i}" style="top:{ltop + i * lh}px;font-size:{lsize}px;line-height:{lh}px">{esc(t)}</div>'
                    for i, t in enumerate(lines))
    css = f"""
#s05-ex {{ opacity: 0; }}
"""
    body = f"""
    <div id="s05-tw" class="fill">{card}{sel}</div>
    {viewer}
    {ldivs}
    {cursor('s05-cur', cs)}
"""
    target = (cell_x + (260 if v else 300), row_y + 46)
    js = f"""
  tl.fromTo('#s05-tb', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.55, ease: 'expo.out' }}, 0);
  tl.fromTo('#s05-tb .sb-tr', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.3, stagger: 0.06 }}, 0.12);
  tl.fromTo('#s05-cur', {{ x: {fmt.W - 200}, y: {fmt.H + 60} }}, {{ x: {target[0]:.0f}, y: {target[1]:.0f}, duration: 0.9, ease: 'power2.inOut' }}, 0.45);
  tl.to('#s05-tb-r0', {{ backgroundColor: '#F1F3F5', duration: 0.15 }}, 1.2);
  hfClick(tl, '#s05-cur', 1.45);
  tl.to('#s05-sel', {{ opacity: 1, duration: 0.08 }}, 1.5);
  hfClick(tl, '#s05-cur', 1.72);
  // the cell opens: the whole chat is this one envelope
  tl.to('#s05-cur', {{ x: {fmt.W - 120}, y: {fmt.H + 80}, duration: 0.6, ease: 'power3.in' }}, 1.9);
  tl.to('#s05-tw', {{ opacity: 0, y: -40, duration: 0.35, ease: 'power2.in' }}, 1.9);
  tl.fromTo('#s05-ex', {{ opacity: 0, scale: 0.94, y: 60 }}, {{ opacity: 1, scale: 1, y: 0, duration: 0.55, ease: 'expo.out' }}, 2.0);
  tl.fromTo('#s05-ex-b .ex-l', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.2, stagger: 0.08 }}, 2.15);
  tl.fromTo('#s05-ex', {{ y: 0 }}, {{ y: -14, duration: {b - a - 2.6:.2f}, ease: 'none', immediateRender: false }}, 2.6);
  {''.join(f"hfReveal(tl, '#s05-l{i}', {2.9 + i * 0.4:.2f}, 0.09);" for i in range(len(lines)))}
"""
    ep.add("s05", a, b, css, body, js)


# =================================================================== s06 brown block: who holds the key?
def s06_block(ep, a, b, v):
    fmt = ep.fmt
    if v:
        q_lines, q_size, q_top = ["Who holds", "the key?"], 124, 700
        lock, lock_top = 104, 300
        you_size, you_top = 220, 440
        claim = ["Chats are encrypted", "on your device", "before we store them.", "", "Your key never", "leaves your device."]
        c_size, c_lh, c_top = 62, 78, 760
    else:
        q_lines, q_size, q_top = ["Who holds the key?"], 120, 470
        lock, lock_top = 88, 120
        you_size, you_top = 200, 230
        claim = ["Chats are encrypted on your device", "before we store them.", "", "Your key never leaves your device."]
        c_size, c_lh, c_top = 64, 80, 540
    q_lh = round(q_size * 1.12)
    qdivs = "".join(f'<div class="card-line serif" id="s06-q{i}" style="top:{q_top + i * q_lh}px;font-size:{q_size}px;line-height:{q_lh}px;color:@CANVAS@">{esc(t)}</div>'
                    for i, t in enumerate(q_lines))
    you_lh = round(you_size * 1.05)
    cdivs = "".join(f'<div class="card-line serif" id="s06-c{i}" style="top:{c_top + i * c_lh}px;font-size:{c_size}px;line-height:{c_lh}px;color:@CANVAS@">{esc(t)}</div>'
                    for i, t in enumerate(claim) if t)
    claim_ids = [i for i, t in enumerate(claim) if t]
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
    reveal = "".join(f"hfReveal(tl, '#s06-c{i}', {2.45 + k * 0.32:.2f}, 0.07);\n  " for k, i in enumerate(claim_ids))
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
        build(LANDSCAPE, VIDEOS / "chuk-16-salary")
    if "9x16" in which:
        build(VERTICAL, VIDEOS / "chuk-16-salary-vertical")
