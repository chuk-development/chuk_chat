#!/usr/bin/env python3
"""Episode 18 "debts" (wave 2, "Who holds the key?"): the spec and the episode-only scenes.

Story (SERIES-PRIVACY.md, Wave 2, row 18): bills and a red "overdue" stamp. The real app:
"Debts: card 2,400, car 6,100, phone 380. Make me a payoff plan.", the answer streams.
"So who has all this now?" The stored encrypted_chats row, the opened envelope: ciphertext
only. Brown block: "Who holds the key?" "You." + the claim. End card.
Claim (PRIVACY_CLAIMS.md, Chats + Key, may say): chats are encrypted on your device before
we store them; your key never leaves your device. Never "nobody reads it" / "end-to-end".

Builds both formats from one spec:
  ../chuk-18-debts/            16:9 1920x1080 (X post)
  ../chuk-18-debts-vertical/   9:16 1080x1920 (Reel, re-laid out, not cropped)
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
from chukvid.cipher import mask_uuid  # noqa: E402
from chukvid.core import cursor, esc, hi  # noqa: E402

import pieces  # noqa: E402
from story import ANSWER, PROMPT  # noqa: E402

MUSIC = VIDEOS.parent / "_shared/music/s4-every-beat-45s.wav"
DUR = 45.0
C = json.loads((HERE / "cipher.json").read_text())
ENV = C["envelope"]
CT = ENV["ciphertext"]

# ------------------------------------------------------------------ cuts on the beat grid
# s4-every-beat: 123.4 BPM, beat 0.49 s; the last beat is 35.06, the track rings out under
# the end card. Rough targets, snapped to the beat grid.
TARGETS = [3.9, 6.9, 13.7, 20.5, 23.0, 28.7, 35.06]


def build(fmt, folder):
    ep = Episode(folder, fmt, DUR, MUSIC, extra_css=ui.ALL_CSS + pieces.CSS)
    ep.write()                                   # scaffold first: `beats` needs the music in place
    grid = beats.ensure(folder)
    cut = beats.cuts(TARGETS, grid, DUR, strong=0.4)
    v = fmt.vertical
    cs = 1.3 if v else 1.0                       # cursor scale

    s01_bills(ep, cut[0], cut[1], v)
    scenes.card(ep, "s02", cut[1], cut[2], ["Three debts.", "No plan yet."] if v else ["Three debts. No plan yet."])
    s03_ask(ep, cut[2], cut[3], v, cs)
    s03b_answer(ep, cut[3], cut[4], v)
    scenes.card(ep, "s04", cut[4], cut[5], ["So who has", "all this now?"] if v else ["So who has all this now?"])
    s05_row(ep, cut[5], cut[6], v, cs)
    s06_block(ep, cut[6], cut[7], v)
    scenes.end_card(ep, "s07", cut[7], DUR)
    ep.write()
    ep.report()
    return ep


# =================================================================== s01 the mess: three bills, the stamp
def s01_bills(ep, a, b, v):
    fmt = ep.fmt
    if v:
        font, width, stf = 28, 560, 80
        pos = {"card": (140, 255, -5), "car": (420, 615, 4), "phone": (160, 975, -3)}
        st = (225, 1300, -6)
    else:
        font, width, stf = 26, 470, 70
        pos = {"card": (200, 350, -6), "car": (760, 240, 3), "phone": (1240, 370, 7)}
        st = (1250, 705, 3)
    bills = "".join(
        f'<div class="s01-w" id="s01-w-{bid}" style="position:absolute;left:{pos[bid][0]}px;top:{pos[bid][1]}px">'
        f'{pieces.bill(f"s01-{bid}", t, rows, dl, amt, font, width)}</div>'
        for bid, t, rows, dl, amt in pieces.BILLS)
    css = f"""
#s01-all {{ transform-origin: {fmt.cx}px {fmt.cy}px; }}
#s01-st {{ left: {st[0]}px; top: {st[1]}px; transform: rotate({st[2]}deg); }}
#s01-st {{ z-index: 3; }}
"""
    body = f"""
    <div id="s01-all" class="fill">
      {bills}
      {pieces.stamp('s01-st', 'OVERDUE', stf)}
    </div>
"""
    drops = "".join(
        f"  tl.fromTo('#s01-w-{bid}', {{ opacity: {1 if i == 0 else 0}, y: {-24 if i == 0 else -60}, rotation: {pos[bid][2] - 4} }}, "
        f"{{ opacity: 1, y: 0, rotation: {pos[bid][2]}, duration: 0.55, ease: 'expo.out' }}, {0.05 + i * 0.32:.2f});\n"
        for i, (bid, *_r) in enumerate(pieces.BILLS))
    js = f"""
{drops}
  // the stamp lands on the phone bill (on its ruled lines, the amounts stay readable)
  tl.fromTo('#s01-st', {{ opacity: 0, scale: 1.9, rotation: {st[2] - 6} }}, {{ opacity: 0.9, scale: 1, rotation: {st[2]}, duration: 0.22, ease: 'power3.in' }}, 1.45);
  tl.fromTo('#s01-w-phone', {{ y: 0 }}, {{ y: 8, duration: 0.07, ease: 'power2.out', yoyo: true, repeat: 1, immediateRender: false }}, 1.67);
  tl.fromTo('#s01-all', {{ scale: 1 }}, {{ scale: 1.05, duration: {b - a:.2f}, ease: 'none' }}, 0);
"""
    ep.add("s01", a, b, css, body, js)


# =================================================================== s03 the real composer: type, send
def s03_ask(ep, a, b, v, cs):
    fmt = ep.fmt
    if v:
        Z = 1.9
        win = dict(left=24, top=400, w=520, h=400)   # app px inside the zoom box
        cw = 460
        grow = 24                                     # the prompt wraps to a second line
    else:
        Z = 2.0
        win = dict(left=60, top=60, w=840, h=420)
        cw = 760
        grow = 0
    W, H = fmt.W / Z, fmt.H / Z
    cl = win["left"] + (win["w"] - cw) / 2
    comp_bottom_y = win["top"] + win["h"] - 44            # app px, the composer's bottom edge
    bottom = H - comp_bottom_y
    comp_top = comp_bottom_y - 135
    field = ((cl + 2 + 14 + 6) * Z, (comp_top + 14 + 14) * Z)
    send = ((cl + cw - 2 - 14 - 22) * Z, (comp_top - grow + 2 + 14 + 18) * Z)
    focus = ((cl + cw / 2) * Z, comp_top * Z)
    inner = f"""
        <div id="s03-win" class="a-win" style="left:{win['left']}px;top:{win['top']}px;width:{win['w']}px;height:{win['h']}px"></div>
        {ui.composer('s03', cw, cl, bottom=bottom)}
        {ui.disclaimer('s03-disc', comp_bottom_y + 8)}
"""
    wrap = "#s03-comp .a-field { white-space: normal; }" if v else ""
    css = f"""
#s03-cam {{ transform-origin: {focus[0]:.0f}px {focus[1]:.0f}px; }}
#s03-comp {{ z-index: 3; }}
{wrap}
"""
    body = f"""
    <div id="s03-cam" class="fill">
      {ui.appz('s03-z', fmt, Z, inner)}
      {cursor('s03-cur', cs)}
    </div>
"""
    type_start = 1.45
    type_end = type_start + len(PROMPT) / 18
    js = f"""
  tl.fromTo('#s03-z', {{ opacity: 0, y: 24 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  tl.set('#s03-caret', {{ opacity: 0 }}, 0);
  // click into the field
  tl.fromTo('#s03-cur', {{ x: {field[0] + 300:.0f}, y: {fmt.H + 60} }}, {{ x: {field[0]:.0f}, y: {field[1]:.0f}, duration: 0.8, ease: 'power2.inOut' }}, 0.25);
  hfShape(tl, '#s03-cur', 0.9, 'ibeam');
  hfClick(tl, '#s03-cur', 1.1, 'ibeam');
  tl.set('#s03-caret', {{ opacity: 1 }}, 1.15);
  tl.set('#s03-ph', {{ display: 'none' }}, {type_start});
  tl.set('#s03-caret', {{ display: 'none' }}, {type_start});
  tl.set('#s03-typed', {{ display: 'inline' }}, {type_start});
  tl.set('#s03-caret2', {{ opacity: 1 }}, {type_start});
  hfShape(tl, '#s03-cur', {type_start + 0.05}, 'arrow');
  tl.to('#s03-cur', {{ x: {field[0] + 120:.0f}, y: {field[1] - (330 if v else 190):.0f}, duration: 0.6, ease: 'power2.out' }}, {type_start + 0.05});
  var end = hfType(tl, document.getElementById('s03-typed'), {PROMPT!r}, {type_start}, 18);
  // send
  tl.to('#s03-cur', {{ x: {send[0]:.0f}, y: {send[1]:.0f}, duration: 0.6, ease: 'power2.inOut' }}, end + 0.1);
  hfShape(tl, '#s03-cur', end + 0.65, 'hand');
  tl.to('#s03-send', {{ backgroundColor: '#C9684A', duration: 0.1 }}, end + 0.65);
  hfClick(tl, '#s03-cur', end + 0.85, 'hand');
  tl.to('#s03-send', {{ scale: 0.9, duration: 0.08 }}, end + 0.85);
  tl.to('#s03-send', {{ scale: 1, backgroundColor: '@ACC@', duration: 0.14 }}, end + 0.93);
  tl.set('#s03-typed', {{ display: 'none' }}, end + 1.0);
  tl.set('#s03-ph', {{ display: 'inline' }}, end + 1.0);
  tl.set('#s03-caret2', {{ opacity: 0 }}, end + 1.0);
  tl.set('#s03-caret', {{ display: 'block', opacity: 1 }}, end + 1.0);
  tl.fromTo('#s03-cam', {{ scale: 1 }}, {{ scale: {1.08 if v else 1.1}, duration: {type_end - 0.4:.2f}, ease: 'power1.inOut' }}, 0.4);
"""
    assert type_end + 1.1 < b - a, (type_end, b - a)
    ep.add("s03", a, b, css, body, js)


# =================================================================== s03b the answer streams
def s03b_answer(ep, a, b, v):
    fmt = ep.fmt
    if v:
        Z, colw, col_top, win_h, pad = 2.2, 440, 236, 452, 16
    else:
        Z, colw, col_top, win_h, pad = 2.0, 728, 126, 300, 56
    W, H = fmt.W / Z, fmt.H / Z
    cx = (W - colw) / 2
    inner = f"""
        <div id="s03b-win" class="a-win" style="left:{cx - pad:.2f}px;top:{col_top - 30}px;width:{colw + 2 * pad}px;height:{win_h}px"></div>
        <div id="s03b-col" class="a-col" style="left:{cx:.2f}px;top:{col_top}px;width:{colw}px">
          {ui.user_message('s03b-u', PROMPT, wrap=True)}
          {ui.answer('s03b-ai', ANSWER)}
        </div>
"""
    ox, oy = (cx * Z, (col_top + 120) * Z) if not v else (fmt.cx, (col_top + 200) * Z)
    css = f"""
#s03b-cam {{ transform-origin: {ox:.0f}px {oy:.0f}px; }}
"""
    body = f"""
    <div id="s03b-cam" class="fill">{ui.appz('s03b-z', fmt, Z, inner)}</div>
"""
    t = 0.55
    streams = []
    for i, p in enumerate(ANSWER):
        streams.append(f"hfStream(tl, '#s03b-ai-p{i}', {t:.2f}, 0.07);")
        t += len(p.split()) * 0.07 + 0.18
    assert t + 1.0 < b - a, (t, b - a)
    js = f"""
  tl.fromTo('#s03b-z', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.3 }}, 0);
  tl.fromTo('#s03b-u-bub', {{ opacity: 0, y: 50 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0.02);
  {chr(10).join('  ' + s for s in streams)}
  tl.fromTo('#s03b-cam', {{ scale: 1 }}, {{ scale: 1.05, duration: {b - a:.2f}, ease: 'power1.inOut' }}, 0);
"""
    ep.add("s03b", a, b, css, body, js)


# =================================================================== s05 the stored row, then the opened envelope
def s05_row(ep, a, b, v, cs):
    fmt = ep.fmt
    uid = mask_uuid(C["user_id"])
    rows_src = [(C["others"][0]["id"], C["others"][0]["payload"], C["others"][0]["updated_at"])] + \
               [(C["row_id"], C["envelope_text"], C["updated_at"])] + \
               [(o["id"], o["payload"], o["updated_at"]) for o in C["others"][1:]]
    mine = 1
    short = lambda u: u[:8] + "…"  # noqa: E731
    if v:
        cols = [("id", "uuid", 250), ("encrypted_payload", "text", 690)]
        rows = [[esc(short(r)), esc(p)] for r, p, _ in rows_src]
        left = round((fmt.W - (64 + 940 + 2)) / 2)
        top = round(fmt.cy - (92 + 72 + 4 * 80) / 2 - 120)
        ex = dict(left=40, top=330, width=1000, ct=51 * 6 - 22)
        line_top, lines, lsize = 1180, ["Your chat,", "as we store it."], 100
        pay_col = 1
    else:
        cols = [("id", "uuid", 300), ("user_id", "uuid", 340), ("encrypted_payload", "text", 640), ("updated_at", "timestamptz", 376)]
        rows = [[esc(mask_uuid(r)), esc(uid), esc(p), esc(ts)] for r, p, ts in rows_src]
        left, top = 100, 230
        ex = dict(left=160, top=120, width=1600, ct=84 * 4 - 20)
        line_top, lines, lsize = 840, ["Your chat, as we store it."], 96
        pay_col = 2
    table = ui.db_table("s05-t", "encrypted_chats", "public", cols, rows, mine=mine, left=left, top=top)
    ct_chars = ex["ct"] if len(CT) > ex["ct"] else None
    more = f"+ {len(CT) - ex['ct']:,} more characters" if ct_chars else None
    viewer = ui.envelope_viewer("s05-ex", "encrypted_payload", "text", f"row {C['row_id'][:8]}…", ENV,
                                ex["left"], ex["top"], ex["width"], ct_chars=ct_chars, more=more, icon="key")
    lh = round(lsize * 1.1)
    ldivs = "".join(f'<div class="card-line serif" id="s05-l{i}" style="top:{line_top + i * lh}px;font-size:{lsize}px;line-height:{lh}px">{esc(t)}</div>'
                    for i, t in enumerate(lines))
    cell_x = left + 64 + sum(c[2] for c in cols[:pay_col])
    cell_y = top + 92 + 72 + 80 * mine
    css = f"""
#s05-ex {{ opacity: 0; }}
#s05-sel {{ left: {cell_x}px; top: {cell_y}px; width: {cols[pay_col][2]}px; height: 80px; }}
"""
    body = f"""
    <div id="s05-tw" class="fill">{table}<div class="sb-sel" id="s05-sel"></div></div>
    {viewer}
    {ldivs}
    {cursor('s05-cur', cs)}
"""
    js = f"""
  tl.fromTo('#s05-t', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.55, ease: 'expo.out' }}, 0);
  tl.fromTo('#s05-t .sb-tr', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.3, stagger: 0.06 }}, 0.12);
  tl.fromTo('#s05-cur', {{ x: {fmt.W - 200}, y: {fmt.H + 60} }}, {{ x: {cell_x + (260 if v else 330)}, y: {cell_y + 40}, duration: 0.9, ease: 'power2.inOut' }}, 0.4);
  tl.to('#s05-t-r{mine}', {{ backgroundColor: '#F1F3F5', duration: 0.15 }}, 1.15);
  hfClick(tl, '#s05-cur', 1.4);
  tl.to('#s05-sel', {{ opacity: 1, duration: 0.08 }}, 1.45);
  hfClick(tl, '#s05-cur', 1.67);
  // the cell opens: the whole value is this envelope
  tl.to('#s05-cur', {{ x: {fmt.W - 120}, y: {fmt.H + 80}, duration: 0.6, ease: 'power3.in' }}, 1.85);
  tl.to('#s05-tw', {{ opacity: 0, y: -40, duration: 0.35, ease: 'power2.in' }}, 1.85);
  tl.fromTo('#s05-ex', {{ opacity: 0, scale: 0.94, y: 60 }}, {{ opacity: 1, scale: 1, y: 0, duration: 0.55, ease: 'expo.out' }}, 1.95);
  tl.fromTo('#s05-ex-b .ex-l', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.2, stagger: 0.08 }}, 2.1);
  tl.fromTo('#s05-ex', {{ y: 0 }}, {{ y: -14, duration: {b - a - 2.55:.2f}, ease: 'none', immediateRender: false }}, 2.55);
  {''.join(f"hfReveal(tl, '#s05-l{i}', {2.75 + i * 0.4:.2f}, 0.09);" for i in range(len(lines)))}
"""
    ep.add("s05", a, b, css, body, js)


# =================================================================== s06 brown block: who holds the key? you.
def s06_block(ep, a, b, v):
    fmt = ep.fmt
    if v:
        lock, lock_top = 104, 300
        q, qsize, qtop = ["Who holds", "the key?"], 112, 450
        you, ysize, ytop = "You.", 230, 712
        claim, csize, ctop = ["Chats are encrypted", "on your device", "before we store them.",
                              "Your key never", "leaves your device."], 56, 1040
    else:
        lock, lock_top = 92, 96
        q, qsize, qtop = ["Who holds the key?"], 100, 236
        you, ysize, ytop = "You.", 200, 372
        claim, csize, ctop = ["Chats are encrypted on your device before we store them.",
                              "Your key never leaves your device."], 50, 684
    qlh, ylh, clh = round(qsize * 1.12), round(ysize * 1.08), round(csize * 1.3)
    qd = "".join(f'<div class="card-line serif" id="s06-q{i}" style="top:{qtop + i * qlh}px;font-size:{qsize}px;line-height:{qlh}px;color:@CANVAS@">{esc(t)}</div>'
                 for i, t in enumerate(q))
    yd = f'<div class="card-line serif" id="s06-you" style="top:{ytop}px;font-size:{ysize}px;line-height:{ylh}px;color:@CANVAS@">{esc(you)}</div>'
    cd = "".join(f'<div class="card-line serif" id="s06-c{i}" style="top:{ctop + i * clh}px;font-size:{csize}px;line-height:{clh}px;color:@TAN@">{esc(t)}</div>'
                 for i, t in enumerate(claim))
    split = 3 if v else 1                         # first claim sentence = lines [0, split)
    css = f"""
#s06-bg {{ background: @BROWN@; }}
#s06-all {{ transform-origin: {fmt.cx}px {fmt.cy}px; }}
#s06-lock {{ position: absolute; left: {(fmt.W - lock) / 2:.0f}px; top: {lock_top}px; width: {lock}px; height: {lock}px; border-radius: 50%; background: @CANVAS@; color: @BROWN@; display: flex; align-items: center; justify-content: center; }}
"""
    body = f"""
    <div id="s06-bg" class="fill"></div>
    <div id="s06-all" class="fill">
      <div id="s06-lock">{hi('h-lock', lock * 0.58)}</div>
      {qd}{yd}{cd}
    </div>
"""
    js = "".join(f"  hfReveal(tl, '#s06-q{i}', {0.15 + i * 0.35:.2f});\n" for i in range(len(q)))
    js += f"""
  tl.fromTo('#s06-you', {{ opacity: 0, y: 40, scale: 0.92 }}, {{ opacity: 1, y: 0, scale: 1, duration: 0.5, ease: 'back.out(1.6)' }}, 1.55);
  tl.fromTo('#s06-lock', {{ opacity: 0, y: 30, scale: 0.7 }}, {{ opacity: 1, y: 0, scale: 1, duration: 0.5, ease: 'back.out(1.5)' }}, 1.6);
  tl.fromTo('#s06-all', {{ scale: 1.0 }}, {{ scale: 1.03, duration: {b - a:.2f}, ease: 'none' }}, 0);
"""
    js += "".join(f"  hfReveal(tl, '#s06-c{i}', {2.55 + (i if i < split else i + 0.8) * 0.3:.2f}, 0.06);\n"
                  for i in range(len(claim)))
    ep.add("s06", a, b, css, body, js)


if __name__ == "__main__":
    which = sys.argv[1:] or ["16x9", "9x16"]
    if "16x9" in which:
        build(LANDSCAPE, VIDEOS / "chuk-18-debts")
    if "9x16" in which:
        build(VERTICAL, VIDEOS / "chuk-18-debts-vertical")
