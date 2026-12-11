#!/usr/bin/env python3
"""Episode 23 "landlord" ("Who holds the key?" series, wave 2): the spec and the scene code.

Story (SERIES-PRIVACY.md, Wave 2 row 23, shared s01-s07 pattern):
  s01 canvas hook: letters from the landlord (generic paper), "€450" underlined,
      a sticky "what did I tell him last time?".
  s02 card: "The landlord wrote again."
  s03a the real sidebar search: "deposit" is typed, the list filters on every key, the old
      October chat is there at once. Line: "Searching your chats happens on your device."
  s03b that chat opens: the October turn, the new prompt is typed and sent.
  s03c the answer streams: the reply to the landlord is drafted.
  s04 card: "So who has all this now?"
  s05 server view: the encrypted_chats row, then the opened envelope (real seal_chat
      ciphertext of this whole chat). "We store only ciphertext."
  s06 brown block: "Who holds the key?" "You." + the claim lines.
  s07 end card.
Claims (PRIVACY_CLAIMS.md, may say):
  Search: "Searching your chats happens on your device. There is no server search."
  Scope: the sidebar search filter only (SidebarDesktop _filterDesktopChats in memory,
  SidebarMobile compute(_filterChatsIsolate)); not a claim about the search_chats tool.
  Chats (the line of 16): "Chats are encrypted on your device before we store them."
  "Our server stores only ciphertext."
Not said: "nobody can read it", "end-to-end" (api.chuk.chat and the model get the prompt in
plain text to answer), anything about the local cache being encrypted.

Builds both formats from one spec:
  ../chuk-23-landlord/            16:9 1920x1080 (X post)
  ../chuk-23-landlord-vertical/   9:16 1080x1920 (Reel, re-laid out, not cropped)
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
import sidebar as sb  # noqa: E402
from story import ANSWER, OLD_ANSWER, OLD_PROMPT, OLD_TITLE, PROMPT  # noqa: E402

MUSIC = VIDEOS.parent / "_shared/music/s3-english-garden-45s.wav"
DUR = 45.0
C = json.loads((HERE / "cipher.json").read_text())
ENV = C["envelope"]
STEPS = [("h-bulb", "User wants a short, firm reply to their landlord.", None)]
CPS = 18                 # prompt typing
QUERY = "deposit"
QUERIES = [""] + [QUERY[:i] for i in range(1, len(QUERY) + 1)]   # one list state per key
SCPS = 5.5               # search typing (episode 11): slower, so each filter step reads

# ------------------------------------------------------------------ cuts on the beat grid
# s3-english-garden: 117 BPM, beat 0.51 s; big hits 18.45, 26.64, 27.66, 34.31; the track
# thins out after 35 and ends near 41. The brown block runs to 37.9 so the claim can be
# read; the end card holds the rest. Rough targets, snapped to beats with strength >= 0.4.
#   s01 hook | s02 card | s03a search | s03b compose | s03c answer | s04 card | s05 server | s06 block | s07 end
TARGETS = [4.08, 6.66, 12.81, 18.95, 25.11, 27.16, 32.26, 37.90]


def build(fmt, folder):
    ep = Episode(folder, fmt, DUR, MUSIC, extra_css=ui.ALL_CSS + sb.CSS + pieces.CSS + EP_CSS)
    ep.write()                                   # scaffold first: `beats` needs the music in place
    grid = beats.ensure(folder)
    cut = beats.cuts(TARGETS, grid, DUR, strong=0.4)
    v = fmt.vertical
    cs = 1.3 if v else 1.0                       # cursor scale

    s01_letters(ep, cut[0], cut[1], v)
    scenes.card(ep, "s02", cut[1], cut[2], ["The landlord", "wrote again."] if v else ["The landlord wrote again."])
    s03_search(ep, cut[2], cut[3], v, cs)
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
.ln-l { position: absolute; font-family: 'Newsreader', serif; font-weight: 600; color: @INK@; white-space: nowrap; letter-spacing: -0.01em; }
"""


# =================================================================== s01 letters from the landlord (hook)
LETTER = [("Dear tenant,", False), None, ("After the final inspection", False), ("we will keep €450", False),
          ("of your deposit for cleaning.", False), None, ("M. Hale", True)]
NOTICE = [("Second letter", True), None, ("Please reply", False), ("within 7 days.", False)]


def s01_letters(ep, a, b, v):
    fmt = ep.fmt
    if v:
        env = pieces.envelope("s01-env", 60, 1190, 560, 320, ["Tenant, Flat 3", "12 Elm Road"], 40, rot=-5)
        notice = pieces.letter("s01-nt", 330, 230, 640, 520, NOTICE, 50, 70, 60, rot=6)
        letter = pieces.letter("s01-lt", 110, 650, 860, 600, LETTER, 52, 72, 60, mark=(3, "under"), rot=-2)
        stk = pieces.sticky("s01-stk", 660, 1180, 340, ["what did I", "tell him", "last time?"], 50, rot=5)
        origin = (fmt.cx, 880)
    else:
        env = pieces.envelope("s01-env", 70, 670, 620, 340, ["Tenant, Flat 3", "12 Elm Road"], 40, rot=-6)
        notice = pieces.letter("s01-nt", 1250, 190, 560, 520, NOTICE, 50, 70, 60, rot=6)
        letter = pieces.letter("s01-lt", 420, 120, 840, 600, LETTER, 52, 72, 60, mark=(3, "under"), rot=-2)
        stk = pieces.sticky("s01-stk", 1420, 640, 340, ["what did I", "tell him", "last time?"], 50, rot=5)
        origin = (fmt.cx, fmt.cy)
    css = f"""
#s01-all {{ transform-origin: {origin[0]:.0f}px {origin[1]:.0f}px; }}
"""
    body = f"""
    <div id="s01-all" class="fill">
      {env}
      {notice}
      {letter}
      {stk}
    </div>
"""
    # frame 0 is the thumbnail: the letter is already on screen
    js = f"""
  tl.fromTo('#s01-lt', {{ y: 30 }}, {{ y: 0, duration: 0.8, ease: 'expo.out' }}, 0.0);
  tl.fromTo('#s01-nt', {{ opacity: 0, x: 80, rotation: 10 }}, {{ opacity: 1, x: 0, rotation: 6, duration: 0.6, ease: 'expo.out' }}, 0.45);
  tl.fromTo('#s01-env', {{ opacity: 0, x: -80, rotation: {-10 if not v else -9} }}, {{ opacity: 1, x: 0, rotation: {-6 if not v else -5}, duration: 0.6, ease: 'expo.out' }}, 0.8);
  {pieces.draw_js('#s01-lt-m path', 1.45, 0.5)}
  tl.fromTo('#s01-stk', {{ opacity: 0, y: -60, rotation: 11 }}, {{ opacity: 1, y: 0, rotation: 5, duration: 0.6, ease: 'expo.out' }}, 2.15);
  tl.fromTo('#s01-all', {{ scale: 1 }}, {{ scale: 1.035, duration: {b - a:.2f}, ease: 'none' }}, 0);
"""
    ep.add("s01", a, b, css, body, js)


# =================================================================== s03a the sidebar search finds the old chat
def search_js(pid, t0, cps=SCPS):
    """The keystrokes (episode 11): one character, one list state at a time."""
    js = [f"tl.set('#{pid}-hint', {{ display: 'none' }}, {t0:.3f});",
          f"tl.set('#{pid}-caret', {{ display: 'none' }}, {t0:.3f});",
          f"tl.set('#{pid}-typed', {{ display: 'inline' }}, {t0:.3f});",
          f"tl.set('#{pid}-caret2', {{ display: 'inline-block' }}, {t0:.3f});",
          f"var tend = hfType(tl, document.getElementById('{pid}-typed'), {QUERY!r}, {t0:.3f}, {cps});"]
    for i in range(1, len(QUERY) + 1):
        t = t0 + i / cps
        js.append(f"tl.set('#{pid}-L{i - 1}', {{ display: 'none' }}, {t:.3f});")
        js.append(f"tl.set('#{pid}-L{i}', {{ display: 'block' }}, {t:.3f});")
    js.append(f"tl.to('#{pid}-clear', {{ opacity: 1, duration: 0.05 }}, {t0 + 1 / cps:.3f});")
    return "\n  ".join(js), t0 + len(QUERY) / cps


def s03_search(ep, a, b, v, cs):
    fmt = ep.fmt
    if v:
        Z, kind, pw = 2.9, "mobile", 360
        win_h = 330                                  # app px shown: head bar to the second result
        wl, wt = (fmt.W / Z - pw) / 2, 250 / Z
        nav_y, list_top, tile_side = 66 + 45, 66 + 2 * 45 - 3 + 6, 12
        lines, lsize, ltop, lx, align = ["Searching your chats", "happens on your device."], 74, 1268, 0, "center"
    else:
        Z, kind, pw = 2.5, "desktop", 320
        win_h = 540
        wl, wt = 44, 24
        nav_y, list_top, tile_side = 64 + 90, 64 + 3 * 45 - 3 + 6, 8
        lines, lsize, ltop, lx, align = ["Searching your chats", "happens on", "your device."], 76, 410, 1010, "left"
    panel = sb.sidebar("s03-sb", kind, 540 if not v else 470, QUERIES, account=not v)
    inner = (f'<div class="a-win" id="s03-win" style="left:{wl:.2f}px;top:{wt:.2f}px;width:{pw}px;height:{win_h}px;'
             f'border-radius:{18 if not v else 22}px">{panel}</div>')
    # targets in video px: the Search row, then the first result (header 10 + 38, tile margin 3, half tile 28)
    sx, sy = (wl + 8 + (8 if v else 0) + 120) * Z, (wt + nav_y + 21) * Z
    tx, ty = (wl + tile_side + 250) * Z, (wt + list_top + 48 + 3 + 34) * Z
    lh = round(lsize * 1.12)
    style = f"left:{lx}px;right:0;text-align:{align}" if not v else "left:0;right:0;text-align:center"
    ldivs = "".join(f'<div class="ln-l" id="s03-l{i}" style="{style};top:{ltop + i * lh}px;font-size:{lsize}px;line-height:{lh}px">{esc(t)}</div>'
                    for i, t in enumerate(lines))
    css = f"""
#s03-cam {{ transform-origin: {fmt.cx}px {fmt.cy}px; }}
"""
    body = f"""
    <div id="s03-cam" class="fill" data-layout-allow-overflow>
      {ui.appz('s03-z', fmt, Z, inner)}
      {ldivs}
      {cursor('s03-cur', cs)}
    </div>
"""
    t_click = 1.35
    t0 = 2.05
    tjs, tend = search_js("s03-sb", t0)
    first = f"#s03-sb-L{len(QUERY)} .sbx-tile"
    js = f"""
  tl.fromTo('#s03-z', {{ opacity: 0, y: 30 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  tl.fromTo('#s03-cur', {{ x: {sx + 260:.0f}, y: {fmt.H + 60} }}, {{ x: {sx:.0f}, y: {sy:.0f}, duration: 0.9, ease: 'power2.inOut' }}, 0.25);
  hfShape(tl, '#s03-cur', 1.05, 'hand');
  tl.to('#s03-sb-searchnav', {{ backgroundColor: '#41413E', duration: 0.1 }}, 1.1);
  hfClick(tl, '#s03-cur', {t_click});
  // the Search row turns into the field (SidebarDesktop/_SidebarMobile._searchActive)
  tl.set('#s03-sb-searchnav', {{ display: 'none' }}, {t_click + 0.1:.2f});
  tl.set('#s03-sb-field', {{ display: 'flex' }}, {t_click + 0.1:.2f});
  tl.to('#s03-sb-caret', {{ opacity: 0, duration: 0.01 }}, {t_click + 0.55:.2f});
  tl.to('#s03-sb-caret', {{ opacity: 1, duration: 0.01 }}, {t_click + 0.85:.2f});
  hfShape(tl, '#s03-cur', {t_click + 0.25:.2f}, 'arrow');
  tl.to('#s03-cur', {{ x: {sx + (330 if v else 360):.0f}, y: {sy + (420 if v else 330):.0f}, duration: 0.6, ease: 'power2.out' }}, {t_click + 0.3:.2f});
  {tjs}
  {''.join(f"hfReveal(tl, '#s03-l{i}', {tend + 0.25 + i * 0.3:.2f});" for i in range(len(lines)))}
  // the old chat is there: hover, click
  tl.to('#s03-cur', {{ x: {tx:.0f}, y: {ty:.0f}, duration: 0.6, ease: 'power2.inOut' }}, tend + 0.45);
  hfShape(tl, '#s03-cur', tend + 0.95, 'hand');
  tl.to(document.querySelector('{first}'), {{ backgroundColor: '#41413E', duration: 0.12 }}, tend + 0.95);
  hfClick(tl, '#s03-cur', tend + 1.75);
  tl.to(document.querySelector('{first}'), {{ backgroundColor: '#4A4A46', duration: 0.08 }}, tend + 1.8);
  tl.fromTo('#s03-cam', {{ scale: 1 }}, {{ scale: 1.035, duration: {b - a:.2f}, ease: 'none' }}, 0);
"""
    assert tend + 2.2 < b - a, (tend, b - a)
    ep.add("s03a", a, b, css, body, js)


# =================================================================== s03b the old chat opens, the new prompt is sent
def s03_compose(ep, a, b, v, cs):
    fmt = ep.fmt
    if v:
        Z = 1.9
        win = dict(left=24, top=150, w=520, h=570)   # app px inside the zoom box
        cw = 460
        col_top = 176
    else:
        Z = 2.0
        win = dict(left=100, top=34, w=760, h=460)
        cw = 608                                     # centredInputWidth = 760 * 0.8 (chat_ui_desktop.dart)
        col_top = 62
    cl = win["left"] + (win["w"] - cw) / 2
    comp_bottom_y = win["top"] + win["h"] - 44
    bottom = fmt.H / Z - comp_bottom_y
    comp_top = comp_bottom_y - 135
    field = ((cl + 2 + 14 + 6) * Z, (comp_top + 2 + 14 + 14) * Z)
    send_x = (cl + cw - 2 - 14 - 22) * Z            # y is read from the page (the field grows)
    inner = f"""
        <div id="s03b-win" class="a-win" style="left:{win['left']}px;top:{win['top']}px;width:{win['w']}px;height:{win['h']}px"></div>
        <div id="s03b-old" class="a-col" style="left:{cl:.2f}px;top:{col_top}px;width:{cw}px">
          {ui.user_message('s03b-ou', OLD_PROMPT, wrap=True)}
          {ui.answer('s03b-oa', [OLD_ANSWER])}
        </div>
        {ui.composer('s03b', cw, cl, bottom=bottom)}
        {ui.disclaimer('s03b-disc', comp_bottom_y + 8)}
"""
    focus = (fmt.cx, (col_top + 120) * Z) if not v else (fmt.cx, fmt.cy)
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
    type_start = 1.3
    type_end = type_start + len(PROMPT) / CPS
    js = f"""
  tl.fromTo('#s03b-z', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.3 }}, 0);
  tl.fromTo('#s03b-old', {{ opacity: 0, y: 20 }}, {{ opacity: 1, y: 0, duration: 0.45, ease: 'expo.out' }}, 0.05);
  tl.set('#s03b-caret', {{ opacity: 0 }}, 0);
  tl.fromTo('#s03b-cur', {{ x: {field[0] + 300:.0f}, y: {fmt.H + 60} }}, {{ x: {field[0]:.0f}, y: {field[1]:.0f}, duration: 0.7, ease: 'power2.inOut' }}, 0.15);
  hfShape(tl, '#s03b-cur', 0.75, 'ibeam');
  hfClick(tl, '#s03b-cur', 0.95, 'ibeam');
  tl.set('#s03b-caret', {{ opacity: 1 }}, 1.0);
  tl.set('#s03b-ph', {{ display: 'none' }}, {type_start});
  tl.set('#s03b-caret', {{ display: 'none' }}, {type_start});
  tl.set('#s03b-typed', {{ display: 'inline' }}, {type_start});
  tl.set('#s03b-caret2', {{ opacity: 1 }}, {type_start});
  hfShape(tl, '#s03b-cur', {type_start + 0.05}, 'arrow');
  tl.to('#s03b-cur', {{ x: {field[0] + 260:.0f}, y: {field[1] - 140:.0f}, duration: 0.6, ease: 'power2.out' }}, {type_start + 0.05});
  var end = hfType(tl, document.getElementById('s03b-typed'), {PROMPT!r}, {type_start}, {CPS});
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
  tl.to('#s03b-cur', {{ x: {send_x:.0f}, y: sendY, duration: 0.45, ease: 'power2.inOut' }}, end + 0.08);
  hfShape(tl, '#s03b-cur', end + 0.5, 'hand');
  tl.to('#s03b-send', {{ backgroundColor: '#C9684A', duration: 0.1 }}, end + 0.5);
  hfClick(tl, '#s03b-cur', end + 0.62, 'hand');
  tl.to('#s03b-send', {{ scale: 0.9, duration: 0.08 }}, end + 0.62);
  tl.to('#s03b-send', {{ scale: 1, backgroundColor: '@ACC@', duration: 0.14 }}, end + 0.7);
  tl.set('#s03b-typed', {{ display: 'none' }}, end + 0.76);
  tl.set('#s03b-ph', {{ display: 'inline' }}, end + 0.76);
  tl.set('#s03b-caret2', {{ opacity: 0 }}, end + 0.76);
  tl.set('#s03b-caret', {{ display: 'block', opacity: 1 }}, end + 0.76);
  tl.fromTo('#s03b-cam', {{ scale: 1 }}, {{ scale: 1.04, duration: {b - a - 1.0:.2f}, ease: 'power1.inOut' }}, 1.0);
"""
    assert type_end + 0.85 < b - a, (type_end, b - a)
    ep.add("s03b", a, b, css, body, js)


# =================================================================== s03c the reply is drafted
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
    wtl, wend = ui.worked_js("s03c", 0.6, len(STEPS))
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
    assert end + 0.5 < b - a, (end, b - a)
    ep.add("s03c", a, b, css, body, js)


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
        lines, ltop, lsize = ["We store only", "ciphertext."], 1200, 100
        right = ""
    else:
        cols = [("id", "uuid", 300), ("user_id", "uuid", 400), ("encrypted_payload", "text", 600), ("updated_at", "timestamptz", 376)]
        uid = mask_uuid_short(C["user_id"])
        rows = [[esc(mask_uuid_short(i)), esc(uid), esc(p[:44]), esc(t)] for i, p, t in rows_src]
        left, top = 98, 230
        cell_x = left + 64 + 300 + 400
        ex = dict(left=160, top=90, width=1600)
        lines, ltop, lsize = ["We store only ciphertext."], 880, 96
        right = "row " + mask_uuid_short(C["row_id"])
    card = ui.db_table("s05-tb", "encrypted_chats", "public", cols, rows, mine=0, left=left, top=top)
    sel_w = cols[-1][2] if v else cols[2][2]
    row_y = top + 92 + 72
    sel = f'<div class="sb-sel" id="s05-sel" style="left:{cell_x}px;top:{row_y}px;width:{sel_w + 2}px;height:80px"></div>'
    viewer = ui.envelope_viewer("s05-ex", "encrypted_payload", "text", right, ENV, ex["left"], ex["top"], ex["width"], icon="key")
    lh = round(lsize * 1.1)
    ldivs = "".join(f'<div class="card-line serif" id="s05-l{i}" style="top:{ltop + i * lh}px;font-size:{lsize}px;line-height:{lh}px">{esc(t)}</div>'
                    for i, t in enumerate(lines))
    css = """
#s05-ex { opacity: 0; }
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
  tl.fromTo('#s05-cur', {{ x: {fmt.W - 200}, y: {fmt.H + 60} }}, {{ x: {target[0]:.0f}, y: {target[1]:.0f}, duration: 0.8, ease: 'power2.inOut' }}, 0.4);
  tl.to('#s05-tb-r0', {{ backgroundColor: '#F1F3F5', duration: 0.15 }}, 1.05);
  hfClick(tl, '#s05-cur', 1.25);
  tl.to('#s05-sel', {{ opacity: 1, duration: 0.08 }}, 1.3);
  hfClick(tl, '#s05-cur', 1.5);
  // the cell opens: the whole chat, old turn and new reply, is this one envelope
  tl.to('#s05-cur', {{ x: {fmt.W - 120}, y: {fmt.H + 80}, duration: 0.6, ease: 'power3.in' }}, 1.65);
  tl.to('#s05-tw', {{ opacity: 0, y: -40, duration: 0.35, ease: 'power2.in' }}, 1.65);
  tl.fromTo('#s05-ex', {{ opacity: 0, scale: 0.94, y: 60 }}, {{ opacity: 1, scale: 1, y: 0, duration: 0.55, ease: 'expo.out' }}, 1.75);
  tl.fromTo('#s05-ex-b .ex-l', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.2, stagger: 0.08 }}, 1.9);
  tl.fromTo('#s05-ex', {{ y: 0 }}, {{ y: -14, duration: {b - a - 2.4:.2f}, ease: 'none', immediateRender: false }}, 2.4);
  {''.join(f"hfReveal(tl, '#s05-l{i}', {2.6 + i * 0.4:.2f}, 0.09);" for i in range(len(lines)))}
"""
    ep.add("s05", a, b, css, body, js)


# =================================================================== s06 brown block: who holds the key?
def s06_block(ep, a, b, v):
    fmt = ep.fmt
    if v:
        q_lines, q_size, q_top = ["Who holds", "the key?"], 124, 700
        lock, lock_top = 104, 290
        you_size, you_top = 220, 420
        claim = ["Chats are encrypted", "on your device", "before we store them.", "", "There is no", "server search."]
        c_size, c_lh, c_top = 64, 80, 740
    else:
        q_lines, q_size, q_top = ["Who holds the key?"], 120, 470
        lock, lock_top = 88, 120
        you_size, you_top = 200, 230
        claim = ["Chats are encrypted on your device", "before we store them.", "", "There is no server search."]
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
    reveal = "".join(f"hfReveal(tl, '#s06-c{i}', {2.3 + k * 0.3:.2f}, 0.07);\n  " for k, i in enumerate(claim_ids))
    js = f"""
  tl.fromTo('#s06-all', {{ scale: 1.0 }}, {{ scale: 1.03, duration: {b - a:.2f}, ease: 'none' }}, 0);
  {''.join(f"hfReveal(tl, '#s06-q{i}', {0.15 + i * 0.35:.2f});" for i in range(len(q_lines)))}
  tl.to('#s06-qw', {{ opacity: 0, y: -30, duration: 0.3, ease: 'power2.in' }}, 1.4);
  tl.fromTo('#s06-lock', {{ opacity: 0, y: 30, scale: 0.7 }}, {{ opacity: 1, y: 0, scale: 1, duration: 0.5, ease: 'back.out(1.5)' }}, 1.55);
  tl.fromTo('#s06-you', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 1.7);
  {reveal}
"""
    ep.add("s06", a, b, css, body, js)


if __name__ == "__main__":
    which = sys.argv[1:] or ["16x9", "9x16"]
    if "16x9" in which:
        build(LANDSCAPE, VIDEOS / "chuk-23-landlord")
    if "9x16" in which:
        build(VERTICAL, VIDEOS / "chuk-23-landlord-vertical")
