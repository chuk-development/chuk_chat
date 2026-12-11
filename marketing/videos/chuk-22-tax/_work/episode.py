#!/usr/bin/env python3
"""Episode 22 "tax" ("Who holds the key?" series): the spec and the episode-only scenes.

Story (SERIES-PRIVACY.md, Wave 2 row 22, shared s01-s07 pattern): a shoebox of receipts ->
"The tax return is due." -> the real app: the Memory gets "- Self-employed since 2024", then in
the workspace "Tax" the prompt "which costs can I deduct?" is typed and sent, the answer
streams and uses the memory -> "So who has all this now?" -> the stored user_preferences row,
then its opened envelope: ciphertext only -> brown block "Who holds the key?" / "You." + the
claim line -> end card.
Claim (PRIVACY_CLAIMS.md, Workspaces and memory + Key, may say): your instructions and memory
are encrypted on your device before they are stored; your key never leaves your device.
Not said: "nobody can read it", "end-to-end", "everything is encrypted".

Builds both formats from one spec:
  ../chuk-22-tax/            16:9 1920x1080 (X post)
  ../chuk-22-tax-vertical/   9:16 1080x1920 (Reel, re-laid out, not cropped)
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
from story import ANSWER, MEMORY, MEMORY_NEW, MEMORY_OLD, PROMPT, WS_NAME  # noqa: E402

MUSIC = VIDEOS.parent / "_shared/music/s4-every-beat-45s.wav"
DUR = 45.0
C = json.loads((HERE / "cipher.json").read_text())
PREFS = C["prefs"]
MEMORY_HINT = ("Long-term knowledge the AI remembers across conversations. The AI can also "
               "update this when it learns important facts or decisions.")   # l10n memoryHint
TYPED_MEM = "\n" + MEMORY_NEW                                       # Enter, then the new line
STEPS = [("h-bulb", "User is self-employed since 2024 and asks about deductions.", None)]
CPS = 18

# ------------------------------------------------------------------ cuts on the beat grid
# s4-every-beat: 123.4 BPM, beat 0.49 s, beats up to 35.06; then the track rings out under
# the end card. Rough targets, snapped to the beat grid.
#   s01 hook | s02 card | s03a memory | s03b compose | s03c answer | s04 card | s05 server | s06 block | s07 end
TARGETS = [3.9, 6.33, 11.21, 15.6, 21.41, 23.86, 29.68, 35.06]


def build(fmt, folder):
    ep = Episode(folder, fmt, DUR, MUSIC, extra_css=ui.ALL_CSS + pieces.CSS + EP_CSS)
    ep.write()                                   # scaffold first: `beats` needs the music in place
    grid = beats.ensure(folder)
    cut = beats.cuts(TARGETS, grid, DUR, strong=0.4)
    v = fmt.vertical
    cs = 1.3 if v else 1.0                       # cursor scale

    s01_hook(ep, cut[0], cut[1], v)
    scenes.card(ep, "s02", cut[1], cut[2], ["The tax return", "is due."] if v else ["The tax return is due."])
    s03_memory(ep, cut[2], cut[3], v, cs)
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


# =================================================================== s01 the shoebox (hook)
R_LAPTOP = [("c", "RECEIPT"), ("dash",), ("lr", "Laptop", "1,249.00"), ("lr", "1 x", "", True), ("dash",), ("lr", "TOTAL", "1,249.00")]
R_TRAIN = [("c", "TICKET"), ("dash",), ("lr", "Train", "39.90"), ("lr", "2nd class", "", True), ("dash",), ("lr", "TOTAL", "39.90")]
R_DESK = [("c", "INVOICE"), ("dash",), ("lr", "Desk", "180.00"), ("lr", "November", "", True)]
R_PHONE = [("c", "RECEIPT"), ("dash",), ("lr", "Phone", "29.99")]
R_SOFT = [("c", "RECEIPT"), ("dash",), ("lr", "Software", "12.00")]


def s01_hook(ep, a, b, v):
    fmt = ep.fmt
    if v:
        bx, by, bw, bh = 130, 1010, 820, 440
        rs, rw, irs, iw = 30, 330, 24, 262
        loose = [pieces.receipt("s01-r0", 60, 330, rw, R_LAPTOP, rs, rot=-7)[0],
                 pieces.receipt("s01-r1", 660, 430, rw, R_TRAIN, rs, rot=6)[0]]
        stk = pieces.sticky("s01-stk", 410, 1170, 260, ["deductible?"], 40, rot=-4)   # stuck on the box front
        origin = (fmt.cx, 1000)
    else:
        bx, by, bw, bh = 600, 580, 720, 380
        rs, rw, irs, iw = 26, 300, 22, 240
        loose = [pieces.receipt("s01-r0", 200, 250, rw, R_LAPTOP, rs, rot=-8)[0],
                 pieces.receipt("s01-r1", 1410, 430, rw, R_TRAIN, rs, rot=7)[0]]
        stk = pieces.sticky("s01-stk", 1450, 80, 300, ["deductible?"], 46, rot=6)
        origin = (fmt.cx, fmt.cy)
    # receipts inside the box, side by side: their tops stick out above the front wall (0.22 bh)
    inside = "".join([
        pieces.receipt("s01-i0", -bw * 0.01, -bh * 0.20, iw, R_DESK, irs, rot=-8, z=3)[0],
        pieces.receipt("s01-i1", bw * 0.345, -bh * 0.30, iw, R_PHONE, irs, rot=3, z=2)[0],
        pieces.receipt("s01-i2", bw * 0.68, -bh * 0.17, iw, R_SOFT, irs, rot=9, z=1)[0],
    ])
    box = pieces.shoebox("s01-box", bx, by, bw, bh, inside)
    css = f"""
#s01-all {{ transform-origin: {origin[0]:.0f}px {origin[1]:.0f}px; }}
"""
    body = f"""
    <div id="s01-all" class="fill">
      {box}
      {''.join(loose)}
      {stk}
    </div>
"""
    js = f"""
  tl.fromTo('#s01-box', {{ y: 40 }}, {{ y: 0, duration: 0.8, ease: 'expo.out' }}, 0.0);
  tl.fromTo('#s01-i0, #s01-i1, #s01-i2', {{ y: 70 }}, {{ y: 0, duration: 0.5, stagger: 0.16, ease: 'back.out(1.6)' }}, 0.25);
  tl.fromTo('#s01-r0', {{ opacity: 0, x: -90, rotation: -16 }}, {{ opacity: 1, x: 0, rotation: {-7 if v else -8}, duration: 0.6, ease: 'expo.out' }}, 0.7);
  tl.fromTo('#s01-r1', {{ opacity: 0, x: 90, rotation: 15 }}, {{ opacity: 1, x: 0, rotation: {6 if v else 7}, duration: 0.6, ease: 'expo.out' }}, 1.05);
  tl.fromTo('#s01-stk', {{ opacity: 0, y: -60, rotation: 12 }}, {{ opacity: 1, y: 0, rotation: {-4 if v else 6}, duration: 0.6, ease: 'expo.out' }}, 1.6);
  tl.fromTo('#s01-all', {{ scale: 1 }}, {{ scale: 1.035, duration: {b - a:.2f}, ease: 'none' }}, 0);
"""
    ep.add("s01", a, b, css, body, js)


# =================================================================== s03a memory: one more line
def s03_memory(ep, a, b, v, cs):
    fmt = ep.fmt
    if v:
        g = dict(Z=2.5, left=12, top=92, w=408, h=520)
    else:
        g = dict(Z=2.2, left=(fmt.W / 2.2 - 800) / 2, top=10, w=800, h=471)
    Z = g["Z"]
    scroll = 0 if v else 20
    info_h = 78.4 if v else 61.6                  # the hint wraps to three lines at 408 px
    field_top = 70 - scroll + 48 + info_h + 12
    save_cy = field_top + 158 + 12 + 48 + 24 + 26
    page = pieces.memory_page("s03-m", g["w"], g["h"], scroll, MEMORY_HINT, MEMORY_OLD, TYPED_MEM)
    inner = f'<div id="s03-win" class="a-win" style="left:{g["left"]:.2f}px;top:{g["top"]}px;width:{g["w"]}px;height:{g["h"]}px">{page}</div>'

    def vid(x, y):
        return ((g["left"] + x) * Z, (g["top"] + y) * Z)
    line2 = MEMORY_OLD.split("\n")[1]
    end2 = vid(16 + 20 + len(line2) * 8.7 + 6, field_top + 16 + 21 * 1.5)
    save = vid(g["w"] / 2 + (120 if v else 170), save_cy)
    n0 = len(MEMORY_OLD)
    css = f"""
#s03-cam {{ transform-origin: {fmt.cx}px {fmt.H * 0.4:.0f}px; }}
"""
    body = f"""
    <div id="s03-cam" class="fill">
      {ui.appz('s03-z', fmt, Z, inner)}
      {cursor('s03-cur', cs)}
    </div>
"""
    t_click = 0.85
    t_type = 1.15
    t_end = t_type + len(TYPED_MEM) / CPS
    counts = "".join(
        f"tl.set('#s03-m-cnt{n0 + i}', {{ display: 'none' }}, {t_type + (i + 1) / CPS:.3f});"
        f"tl.set('#s03-m-cnt{n0 + i + 1}', {{ display: 'inline' }}, {t_type + (i + 1) / CPS:.3f});"
        for i in range(len(TYPED_MEM)))
    js = f"""
  tl.fromTo('#s03-z', {{ opacity: 0, y: 30 }}, {{ opacity: 1, y: 0, duration: 0.45, ease: 'expo.out' }}, 0);
  tl.fromTo('#s03-cur', {{ x: {fmt.W - 160}, y: {fmt.H + 60} }}, {{ x: {end2[0]:.0f}, y: {end2[1]:.0f}, duration: 0.65, ease: 'power2.inOut' }}, 0.1);
  hfShape(tl, '#s03-cur', 0.65, 'ibeam');
  hfClick(tl, '#s03-cur', {t_click}, 'ibeam');
  tl.to('#s03-m-ring', {{ opacity: 1, duration: 0.08 }}, {t_click + 0.05});
  tl.set('#s03-m-caret', {{ opacity: 1 }}, {t_click + 0.08});
  hfShape(tl, '#s03-cur', {t_type + 0.05}, 'arrow');
  tl.to('#s03-cur', {{ x: {end2[0] + 260:.0f}, y: {end2[1] + 200:.0f}, duration: 0.6, ease: 'power2.out' }}, {t_type + 0.05});
  var e = hfType(tl, document.getElementById('s03-m-typed'), {TYPED_MEM!r}, {t_type}, {CPS});
  {counts}
  // the first change enables Save changes (_hasAnyChanges)
  tl.set('#s03-m-save', {{ backgroundColor: '@ACC@', color: '@FG@' }}, {t_type + 1 / CPS:.3f});
  tl.to('#s03-cur', {{ x: {save[0]:.0f}, y: {save[1]:.0f}, duration: 0.55, ease: 'power2.inOut' }}, e + 0.1);
  hfShape(tl, '#s03-cur', e + 0.6, 'hand');
  hfClick(tl, '#s03-cur', e + 0.75, 'hand');
  tl.to('#s03-m-save', {{ scale: 0.97, backgroundColor: '#C9684A', duration: 0.08 }}, e + 0.75);
  tl.to('#s03-m-save', {{ scale: 1, duration: 0.12 }}, e + 0.83);
  // saved: nothing changed any more, the button is disabled again
  tl.set('#s03-m-save', {{ backgroundColor: 'rgba(232,228,216,0.12)', color: 'rgba(232,228,216,0.38)' }}, e + 1.05);
  tl.fromTo('#s03-cam', {{ scale: 1 }}, {{ scale: {1.03 if v else 1.025}, duration: {b - a - 0.4:.2f}, ease: 'power1.inOut' }}, 0.4);
"""
    assert t_end + 1.3 < b - a, (t_end, b - a)
    ep.add("s03a", a, b, css, body, js)


# =================================================================== s03b the prompt, in the workspace "Tax"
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
    send = ((cl + cw - 2 - 14 - 22) * Z, (comp_top + 2 + 14 + 18) * Z)
    comp = pieces.with_ws(ui.composer('s03b', cw, cl, bottom=bottom), pieces.ws_chip('s03b-ws', WS_NAME))
    inner = f"""
        <div id="s03b-win" class="a-win" style="left:{win['left']}px;top:{win['top']}px;width:{win['w']}px;height:{win['h']}px"></div>
        {comp}
        {ui.disclaimer('s03b-disc', comp_bottom_y + 8)}
"""
    focus = (field[0] + 120, field[1] + 60)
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
    type_start = 1.2
    type_end = type_start + len(PROMPT) / CPS
    js = f"""
  tl.fromTo('#s03b-z', {{ opacity: 0, y: 24 }}, {{ opacity: 1, y: 0, duration: 0.45, ease: 'expo.out' }}, 0);
  tl.fromTo('#s03b-ws', {{ scale: 0.92 }}, {{ scale: 1, duration: 0.4, ease: 'back.out(2)' }}, 0.3);
  tl.set('#s03b-caret', {{ opacity: 0 }}, 0);
  tl.fromTo('#s03b-cur', {{ x: {field[0] + 300:.0f}, y: {fmt.H + 60} }}, {{ x: {field[0]:.0f}, y: {field[1]:.0f}, duration: 0.65, ease: 'power2.inOut' }}, 0.1);
  hfShape(tl, '#s03b-cur', 0.7, 'ibeam');
  hfClick(tl, '#s03b-cur', 0.88, 'ibeam');
  tl.set('#s03b-caret', {{ opacity: 1 }}, 0.93);
  tl.set('#s03b-ph', {{ display: 'none' }}, {type_start});
  tl.set('#s03b-caret', {{ display: 'none' }}, {type_start});
  tl.set('#s03b-typed', {{ display: 'inline' }}, {type_start});
  tl.set('#s03b-caret2', {{ opacity: 1 }}, {type_start});
  hfShape(tl, '#s03b-cur', {type_start + 0.05}, 'arrow');
  tl.to('#s03b-cur', {{ x: {field[0] + 260:.0f}, y: {field[1] - 140:.0f}, duration: 0.6, ease: 'power2.out' }}, {type_start + 0.05});
  var end = hfType(tl, document.getElementById('s03b-typed'), {PROMPT!r}, {type_start}, {CPS});
  tl.to('#s03b-cur', {{ x: {send[0]:.0f}, y: {send[1]:.0f}, duration: 0.45, ease: 'power2.inOut' }}, end + 0.08);
  hfShape(tl, '#s03b-cur', end + 0.5, 'hand');
  tl.to('#s03b-send', {{ backgroundColor: '#C9684A', duration: 0.1 }}, end + 0.5);
  hfClick(tl, '#s03b-cur', end + 0.62, 'hand');
  tl.to('#s03b-send', {{ scale: 0.9, duration: 0.08 }}, end + 0.62);
  tl.to('#s03b-send', {{ scale: 1, backgroundColor: '@ACC@', duration: 0.14 }}, end + 0.7);
  tl.set('#s03b-typed', {{ display: 'none' }}, end + 0.76);
  tl.set('#s03b-ph', {{ display: 'inline' }}, end + 0.76);
  tl.set('#s03b-caret2', {{ opacity: 0 }}, end + 0.76);
  tl.set('#s03b-caret', {{ display: 'block', opacity: 1 }}, end + 0.76);
  tl.fromTo('#s03b-cam', {{ scale: 1 }}, {{ scale: 1.05, duration: {b - a - 0.8:.2f}, ease: 'power1.inOut' }}, 0.8);
"""
    assert type_end + 0.85 < b - a, (type_end, b - a)
    ep.add("s03b", a, b, css, body, js)


# =================================================================== s03c the answer streams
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
    wtl, wend = ui.worked_js("s03c", 0.5, len(STEPS))
    p1_at = wend + 0.2 + len(ANSWER[0].split()) * 0.085 + 0.25
    inner = f"""
        <div id="s03c-win" class="a-win" style="left:{cx - (16 if v else 56):.2f}px;top:{win_top}px;width:{colw + (32 if v else 112)}px;height:{win_h}px"></div>
        <div id="s03c-col" class="a-col" style="left:{cx:.2f}px;top:{col_top}px;width:{colw}px">
          {ui.user_message('s03c-u', PROMPT, wrap=True)}
          {ui.worked('s03c', 3, STEPS)}
          {ui.answer('s03c-ai', ANSWER)}
        </div>
"""
    ox, oy = fmt.cx, (fmt.cy if v else (win_top + 180) * Z)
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
    assert end + 0.6 < b - a, (end, b - a)
    ep.add("s03c", a, b, css, body, js)


# =================================================================== server-side helpers (as 12)
def big_table_css(cid):
    return f"""
#{cid} .sb-td, #{cid} .sb-th, #{cid} .sb-th span, #{cid} .sb-btn, #{cid} .sb-tag {{ font-size: 30px; }}
#{cid} .sb-th span {{ color: #889096; }}
#{cid} .sb-name {{ font-size: 36px; }}
#{cid} .sb-td {{ font-family: 'ChukMono', monospace; font-variant-ligatures: none; }}
"""


def viewer_css(cid):
    return f"#{cid} .ex-bar, #{cid} .ex-bar .sb-tag, #{cid} .ex-bar span {{ font-size: 30px !important; }}\n"


def serif_lines(cid, lines, top, size, color="@INK@"):
    lh = round(size * 1.1)
    return "".join(f'<div class="card-line serif" id="{cid}-l{i}" style="top:{top + i * lh}px;font-size:{size}px;'
                   f'line-height:{lh}px;color:{color}">{esc(t)}</div>' for i, t in enumerate(lines))


# =================================================================== s05 the stored memory row, then its envelope
def s05_server(ep, a, b, v, cs):
    fmt = ep.fmt
    me = PREFS[0]
    if v:
        cid = "s05-rp"
        card = pieces.record_panel(cid, "user_preferences", "row", [
            ("user_id", "uuid", esc(mask_uuid_short(me["user_id"]))),
            ("identity_memory", "text", esc(me["text"])),
            ("updated_at", "timestamptz", esc(me["updated_at"]))], 40, 250, 1000, ui.SVG["table"])
        lines, ltop, lsize = ["Your memory,", "as we store it."], 1250, 100
        css = f"#{cid} .sb-name {{ font-size: 40px; }} #{cid} .sb-tag {{ font-size: 34px; }} #{cid} .sb-bar {{ height: 92px; }}"
        body = f"""
    {card}
    {serif_lines('s05', lines, ltop, lsize)}
"""
        js = f"""
  tl.fromTo('#{cid}', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  tl.fromTo('#{cid} .rp-f', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.25, stagger: 0.08 }}, 0.1);
  tl.fromTo('#{cid}-v1', {{ backgroundColor: '#F8F9FA' }}, {{ backgroundColor: '#EEF0F3', duration: 0.3 }}, 0.9);
  tl.fromTo('#{cid}', {{ y: 0 }}, {{ y: -12, duration: {b - a - 0.6:.2f}, ease: 'none', immediateRender: false }}, 0.6);
  {''.join(f"hfReveal(tl, '#s05-l{i}', {1.4 + i * 0.35:.2f});" for i in range(len(lines)))}
"""
        ep.add("s05", a, b, css, body, js)
        return
    cid = "s05-tb"
    cols = [("user_id", "uuid", 300), ("identity_memory", "text", 860), ("updated_at", "timestamptz", 500)]
    rows = [[esc(mask_uuid_short(r["user_id"])), esc(r["text"][:44]), esc(r["updated_at"])] for r in PREFS]
    left, top = 97, 250
    card = ui.db_table(cid, "user_preferences", "public", cols, rows, mine=0, left=left, top=top)
    cx = left + 64 + 300
    sel = f'<div class="sb-sel" id="s05-sel" style="left:{cx}px;top:{top + 92 + 72}px;width:862px;height:80px"></div>'
    target = (cx + 420, top + 92 + 72 + 46)
    viewer = ui.envelope_viewer("s05-ex", "identity_memory", "text", f"{len(me['text'])} characters",
                                me["envelope"], 160, 150, 1600, icon="key")
    lines, ltop, lsize = ["Your memory, as we store it."], 790, 96
    css = f"""
{big_table_css(cid)}
{viewer_css('s05-ex')}
#s05-ex {{ opacity: 0; }}
"""
    body = f"""
    <div id="s05-tw" class="fill">{card}{sel}</div>
    {viewer}
    {serif_lines('s05', lines, ltop, lsize)}
    {cursor('s05-cur', cs)}
"""
    js = f"""
  tl.fromTo('#{cid}', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  tl.fromTo('#{cid} .sb-tr', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.25, stagger: 0.07 }}, 0.1);
  tl.fromTo('#s05-cur', {{ x: {fmt.W - 200}, y: {fmt.H + 60} }}, {{ x: {target[0]:.0f}, y: {target[1]:.0f}, duration: 0.8, ease: 'power2.inOut' }}, 0.35);
  tl.to('#{cid}-r0', {{ backgroundColor: '#F1F3F5', duration: 0.15 }}, 1.05);
  hfClick(tl, '#s05-cur', 1.2);
  tl.to('#s05-sel', {{ opacity: 1, duration: 0.08 }}, 1.25);
  hfClick(tl, '#s05-cur', 1.45);
  tl.to('#s05-cur', {{ x: {fmt.W - 120}, y: {fmt.H + 80}, duration: 0.55, ease: 'power3.in' }}, 1.65);
  tl.to('#s05-tw', {{ opacity: 0, y: -40, duration: 0.3, ease: 'power2.in' }}, 1.65);
  tl.fromTo('#s05-ex', {{ opacity: 0, scale: 0.94, y: 60 }}, {{ opacity: 1, scale: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 1.75);
  tl.fromTo('#s05-ex-b .ex-l', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.18, stagger: 0.07 }}, 1.85);
  tl.fromTo('#s05-ex', {{ y: 0 }}, {{ y: -12, duration: {b - a - 2.35:.2f}, ease: 'none', immediateRender: false }}, 2.35);
  {''.join(f"hfReveal(tl, '#s05-l{i}', {2.6 + i * 0.35:.2f}, 0.08);" for i in range(len(lines)))}
"""
    ep.add("s05", a, b, css, body, js)


# =================================================================== s06 brown block: who holds the key?
def s06_block(ep, a, b, v):
    fmt = ep.fmt
    if v:
        q_lines, q_size, q_top = ["Who holds", "the key?"], 124, 700
        lock, lock_top = 104, 380
        you_size, you_top = 220, 520
        claim = ["Instructions and memory", "are encrypted", "on your device", "before they are stored.", "",
                 "Your key never", "leaves your device."]
        c_size, c_lh, c_top = 62, 76, 820
    else:
        q_lines, q_size, q_top = ["Who holds the key?"], 120, 470
        lock, lock_top = 88, 100
        you_size, you_top = 200, 205
        claim = ["Instructions and memory are encrypted", "on your device before they are stored.", "",
                 "Your key never leaves your device."]
        c_size, c_lh, c_top = 64, 80, 520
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
    # 9:16 has more claim lines: a faster timing, so the last line is whole >= 2.5 s before the
    # end card (hfReveal: last word starts 2 x 0.07 s later and runs 0.32 s)
    t_out, t_lock, t_you, t_c, step = (1.2, 1.3, 1.4, 1.75, 0.12) if v else (1.45, 1.6, 1.75, 2.3, 0.3)
    reveal = "".join(f"hfReveal(tl, '#s06-c{i}', {t_c + k * step:.2f}, 0.07);\n  " for k, i in enumerate(claim_ids))
    last_done = t_c + (len(claim_ids) - 1) * step + 0.07 * (len(claim[claim_ids[-1]].split()) - 1) + 0.32
    assert not v or b - a - last_done >= 2.5, (b - a, last_done)
    js = f"""
  tl.fromTo('#s06-all', {{ scale: 1.0 }}, {{ scale: 1.03, duration: {b - a:.2f}, ease: 'none' }}, 0);
  {''.join(f"hfReveal(tl, '#s06-q{i}', {0.15 + i * 0.35:.2f});" for i in range(len(q_lines)))}
  tl.to('#s06-qw', {{ opacity: 0, y: -30, duration: 0.3, ease: 'power2.in' }}, {t_out});
  tl.fromTo('#s06-lock', {{ opacity: 0, y: 30, scale: 0.7 }}, {{ opacity: 1, y: 0, scale: 1, duration: 0.5, ease: 'back.out(1.5)' }}, {t_lock});
  tl.fromTo('#s06-you', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, {t_you});
  {reveal}
"""
    ep.add("s06", a, b, css, body, js)


if __name__ == "__main__":
    which = sys.argv[1:] or ["16x9", "9x16"]
    if "16x9" in which:
        build(LANDSCAPE, VIDEOS / "chuk-22-tax")
    if "9x16" in which:
        build(VERTICAL, VIDEOS / "chuk-22-tax-vertical")
