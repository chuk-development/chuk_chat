#!/usr/bin/env python3
"""Episode 25 "open-office": the spec and the episode-only scene code.

Story (SERIES-PRIVACY.md, Wave 2, row 25, "the jab"): an open office drawn in 08's
no-people grammar. Desks are simple shapes; on every desk a fully generic chat window
(no name, no logo, no real product's colours or layout). Everyone pastes company numbers
in ("Q3 revenue 4.2M, layoffs planned"). The intern's desk stays empty. "Who holds the
key?" A pause (the music dips). Then the real Chuk Chat app: the same numbers, the answer
streams; the stored row is ciphertext. "Me." and the claim line. End card.
Claim (PRIVACY_CLAIMS.md, Chats + Key, may say): chats are encrypted on your device before
we store them; our server stores only ciphertext; your key never leaves your device.
Not said: "nobody can read it", "end-to-end", "not even we", anything about other products.

Builds both formats from one spec:
  ../chuk-25-open-office/            16:9 1920x1080
  ../chuk-25-open-office-vertical/   9:16 1080x1920 (re-laid out, not cropped)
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
import pieces as P  # noqa: E402
from story import ANSWER, PROMPT  # noqa: E402

MUSIC = VIDEOS.parent / "_shared/music/s2-sky-falling-45s.wav"
DUR = 45.0
C = json.loads((HERE / "cipher.json").read_text())
CPS = 18                                                     # typing, chars/s

# the office: what each desk pastes (fictional company, no real names)
FIRST = {
    "A": "Salary bands 2027, all staff",
    "B": "Offer for Leeds site: 18M",
    "C": "Board deck: runway 7 months",
    "D": "Q3 revenue 4.2M, layoffs planned",
    "E": "Customer list, 3,400 emails",
}
MORE = {                                                     # the close-up: two more each
    "D": ["Draft the memo.", "Add the names of the 12."],
    "A": ["Make it a table.", "Sort by highest pay."],
    "B": ["Draft our reply.", "Keep it secret for now."],
}

# ------------------------------------------------------------------ cuts on the beat grid
# s2-sky-falling: 122.6 BPM, beat 0.49 s. Hits 5.66, 12.02, 16.91; quiet dip 18-19.8 = the
# pause after the question; 19.86 the app; 27.48 the track opens up = the server; fade-out
# from 42.5 under the end card. Rough targets, snapped to the beat grid.
TARGETS = [5.66, 12.02, 16.91, 19.86, 24.75, 27.48, 32.85, 38.73]


def build(fmt, folder):
    ep = Episode(folder, fmt, DUR, MUSIC, extra_css=ui.ALL_CSS + P.CSS + EP_CSS)
    ep.write()                                   # scaffold first: `beats` needs the music in place
    grid = beats.ensure(folder)
    cut = beats.cuts(TARGETS, grid, DUR, strong=0.3)
    v = fmt.vertical
    cs = 1.3 if v else 1.0                       # cursor scale

    s01_office(ep, cut[0], cut[1], v)
    s02_close(ep, cut[1], cut[2], v)
    s03_intern(ep, cut[2], cut[3], v)
    # the question, then a pause: the music dips, nothing moves
    scenes.card(ep, "s04", cut[3], cut[4], ["Who holds", "the key?"] if v else ["Who holds the key?"],
                push=1.008)
    s05_compose(ep, cut[4], cut[5], v, cs)
    s06_answer(ep, cut[5], cut[6], v)
    s07_server(ep, cut[6], cut[7], v, cs)
    s08_block(ep, cut[7], cut[8], v)
    scenes.end_card(ep, "s09", cut[8], DUR)
    ep.write()
    ep.report()
    return ep


EP_CSS = """
.nul { color: #889096; }
"""


# =================================================================== the office layout
def office_layout(fmt):
    """[(key, cx, top, scale)] in video px, plus the serif line block."""
    if fmt.vertical:
        s = 0.78
        rows = [("A", "B"), ("C", "D"), ("E", "F")]
        tops = [410, 820, 1230]
        cxs = [270, 810]
        desks = [(k, cxs[j], tops[i], s) for i, r in enumerate(rows) for j, k in enumerate(r)]
        line = dict(lines=["Monday morning.", "Open office."], top=236, size=72)
    else:
        desks = [(k, cx, 210, 0.6) for k, cx in zip("ABC", (340, 960, 1580))]
        desks += [(k, cx, 590, 0.86) for k, cx in zip("DEF", (340, 960, 1580))]
        line = dict(lines=["Monday morning. Open office."], top=62, size=80)
    return desks, line


def serif_lines(cid, lines, top, size, color="@INK@"):
    lh = round(size * 1.12)
    return "".join(f'<div class="card-line serif" id="{cid}-l{i}" style="top:{top + i * lh}px;font-size:{size}px;'
                   f'line-height:{lh}px;color:{color}">{esc(t)}</div>' for i, t in enumerate(lines))


def intern_focus(fmt):
    """Centre of the intern's monitor (desk F) in video px."""
    for k, cx, top, s in office_layout(fmt)[0]:
        if k == "F":
            return cx, top + s * P.MON_H / 2, s


def blink(sel, t0, t1, period=0.5):
    out, t, on = [], t0, True
    while t < t1:
        out.append(f"tl.set('{sel}', {{ opacity: {1 if on else 0} }}, {t:.2f});")
        on = not on
        t += period
    return "".join(out)


# =================================================================== s01 the open office: everyone pastes
def s01_office(ep, a, b, v):
    fmt = ep.fmt
    desks, line = office_layout(fmt)
    html, js = [], []
    order = ["D", "A", "B", "E", "C"]
    for k, cx, top, s in desks:
        if k == "F":
            win = P.gw("s01-wF")
            html.append(P.desk("s01-dF", cx, top, s, win, plate="Intern"))
            continue
        win = P.gw(f"s01-w{k}", new=FIRST[k])
        html.append(P.desk(f"s01-d{k}", cx, top, s, win, mug=k in "BE"))
        t0 = 1.0 + order.index(k) * 0.3
        j, end = P.gw_js(f"s01-w{k}", FIRST[k], t0, CPS)
        js.append(j)
        assert end < b - a - 0.4, (k, end, b - a)
    js.append(blink("#s01-wF-c", 0.6, b - a))
    rise = "".join(
        f"tl.fromTo('#s01-d{k}', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, {0.05 + i * 0.06:.2f});"
        for i, (k, *_r) in enumerate(desks))
    fx, fy, _ = intern_focus(fmt)
    css = f"""
#s01-all {{ transform-origin: {fmt.cx}px {fmt.cy}px; }}
"""
    body = f"""
    <div id="s01-all" class="fill">
      {serif_lines('s01', line['lines'], line['top'], line['size'])}
      {''.join(html)}
    </div>
"""
    js_all = f"""
  {rise}
  {''.join(f"hfReveal(tl, '#s01-l{i}', {0.35 + i * 0.4:.2f});" for i in range(len(line['lines'])))}
  {chr(10).join('  ' + x for x in js)}
  tl.fromTo('#s01-all', {{ scale: 1 }}, {{ scale: 1.03, duration: {b - a:.2f}, ease: 'none' }}, 0);
"""
    ep.add("s01", a, b, css, body, js_all)


# =================================================================== s02 close-up: more goes in
def s02_close(ep, a, b, v):
    fmt = ep.fmt
    if v:
        keys, Zm = ["D", "B"], 1.7
        mw, mh = P.MON_W * Zm, P.MON_H * Zm
        pos = [((fmt.W - mw) / 2, 250), ((fmt.W - mw) / 2, 810)]
        line = dict(lines=["Every number", "goes in."], top=1388, size=84)
    else:
        keys, Zm = ["D", "A", "B"], 1.25
        mw, mh = P.MON_W * Zm, P.MON_H * Zm
        gap = 44
        x0 = (fmt.W - 3 * mw - 2 * gap) / 2
        pos = [(x0 + i * (mw + gap), 190) for i in range(3)]
        line = dict(lines=["Every number goes in."], top=700, size=96)
    html, js = [], []
    for i, k in enumerate(keys):
        m1, m2 = MORE[k]
        # the second message gets its own bubble id: type m1, send; type m2, send
        win = P.gw(f"s02-w{k}", history=[FIRST[k]], new=m1)
        win = win.replace(f'id="s02-w{k}-nb" style="display:none">{esc(m1)}</div>',
                          f'id="s02-w{k}-nb" style="display:none">{esc(m1)}</div>'
                          f'<div class="gw-b" id="s02-w{k}-nb2" style="display:none">{esc(m2)}</div>')
        x, y = pos[i]
        html.append(f'<div class="mon" id="s02-m{k}" style="left:{x / Zm:.2f}px;top:{y / Zm:.2f}px;zoom:{Zm}">{win}</div>')
        t0 = 0.6 + i * 0.2
        j1, e1 = P.gw_js(f"s02-w{k}", m1, t0, CPS)
        t1 = e1 + 0.2
        # second message: retype into the same input, its own bubble
        j2, e2 = P.gw_js(f"s02-w{k}", m2, t1, CPS)
        j2 = (j2.replace(f"#s02-w{k}-nb'", f"#s02-w{k}-nb2'")
                .replace(f"var e_s02_w{k} =", f"var f_s02_w{k} =")
                .replace(f"tl.set('#s02-w{k}-t', {{ display: 'none' }}", f"tl.set('#s02-w{k}-t2', {{ display: 'none' }}")
                .replace(f"document.getElementById('s02-w{k}-t')", f"document.getElementById('s02-w{k}-t2')"))
        js += [j1, j2]
        assert e2 < b - a - 1.4, (k, e2, b - a)
    body_mons = "".join(html)
    # a second typed span per window for the second message (the first one is hidden on send)
    for k in keys:
        body_mons = body_mons.replace(f'<span id="s02-w{k}-t"></span>',
                                      f'<span id="s02-w{k}-t"></span><span id="s02-w{k}-t2"></span>')
    css = f"""
#s02-all {{ transform-origin: {fmt.cx}px {fmt.H * 0.4:.0f}px; }}
"""
    body = f"""
    <div id="s02-all" class="fill">
      {body_mons}
      {serif_lines('s02', line['lines'], line['top'], line['size'])}
    </div>
"""
    js_all = f"""
  tl.fromTo('#s02-all .mon', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.45, stagger: 0.08, ease: 'expo.out' }}, 0);
  {chr(10).join('  ' + x for x in js)}
  {''.join(f"hfReveal(tl, '#s02-l{i}', {b - a - 1.4 + i * 0.35:.2f});" for i in range(len(line['lines'])))}
  tl.fromTo('#s02-all', {{ scale: 1 }}, {{ scale: 1.035, duration: {b - a:.2f}, ease: 'none' }}, 0);
"""
    ep.add("s02", a, b, css, body, js_all)


# =================================================================== s03 the whole office, then the intern's desk
def s03_intern(ep, a, b, v):
    fmt = ep.fmt
    desks, _ = office_layout(fmt)
    html = []
    for k, cx, top, s in desks:
        if k == "F":
            html.append(P.desk("s03-dF", cx, top, s, P.gw("s03-wF"), plate="Intern"))
            continue
        hist = [FIRST[k]] + MORE.get(k, [])
        html.append(P.desk(f"s03-d{k}", cx, top, s, P.gw(f"s03-w{k}", history=hist), mug=k in "BE"))
    fx, fy, s = intern_focus(fmt)
    zoom = 1.75 if v else 1.7
    tx, ty = fmt.cx - fx, (fmt.cy - fy) if v else (fmt.H * 0.5 - fy)
    css = f"""
#s03-all {{ transform-origin: {fx:.0f}px {fy:.0f}px; }}
"""
    body = f"""
    <div id="s03-all" class="fill">
      {''.join(html)}
    </div>
"""
    js = f"""
  tl.set('#s03-wF-c', {{ opacity: 1 }}, 0);
  {blink('#s03-wF-c', 0.5, b - a)}
  tl.fromTo('#s03-all', {{ scale: 1, x: 0, y: 0 }}, {{ scale: {zoom}, x: {tx:.0f}, y: {ty:.0f}, duration: {b - a - 1.0:.2f}, ease: 'power2.inOut' }}, 0.8);
"""
    ep.add("s03", a, b, css, body, js)


# =================================================================== s05 the real app: the same numbers into Chuk Chat
def s05_compose(ep, a, b, v, cs):
    fmt = ep.fmt
    if v:
        Z = 1.9
        win = dict(w=520, h=460)
        win["left"] = (fmt.W / Z - win["w"]) / 2
        win["top"] = round(880 / Z - win["h"] / 2)
        cw = 460
        lines = 2                                 # the prompt wraps in the multi-line field
    else:
        Z = 2.0
        win = dict(w=640, h=420)
        win["left"] = (fmt.W / Z - win["w"]) / 2
        win["top"] = 60
        cw = 560
        lines = 1
    H = fmt.H / Z
    cl = win["left"] + (win["w"] - cw) / 2
    comp_bottom_y = win["top"] + win["h"] - 44
    bottom = H - comp_bottom_y
    comp_top0 = comp_bottom_y - 135                       # empty composer
    comp_top1 = comp_bottom_y - 135 - (lines - 1) * 23.8  # with the typed prompt
    field = ((cl + 2 + 14 + 6) * Z, (comp_top0 + 2 + 14 + 14) * Z)
    send = ((cl + cw - 2 - 14 - 22) * Z, (comp_top1 + 2 + 14 + 18) * Z)
    inner = f"""
        <div id="s05-win" class="a-win" style="left:{win['left']:.2f}px;top:{win['top']}px;width:{win['w']}px;height:{win['h']}px"></div>
        {ui.composer('s05', cw, cl, bottom=bottom)}
        {ui.disclaimer('s05-disc', comp_bottom_y + 8)}
"""
    wrap_css = "#s05-comp .a-field { white-space: normal; }" if v else ""
    css = f"""
#s05-cam {{ transform-origin: {fmt.cx:.0f}px {field[1]:.0f}px; }}
#s05-comp {{ z-index: 3; }}
{wrap_css}
"""
    body = f"""
    <div id="s05-cam" class="fill">
      {ui.appz('s05-z', fmt, Z, inner)}
      {cursor('s05-cur', cs)}
    </div>
"""
    t_click = 0.85
    type_start = 1.0
    type_end = type_start + len(PROMPT) / CPS
    js = f"""
  tl.fromTo('#s05-z', {{ opacity: 0, y: 24 }}, {{ opacity: 1, y: 0, duration: 0.45, ease: 'expo.out' }}, 0);
  tl.set('#s05-caret', {{ opacity: 0 }}, 0);
  tl.fromTo('#s05-cur', {{ x: {fmt.W - 220}, y: {fmt.H + 60} }}, {{ x: {field[0]:.0f}, y: {field[1]:.0f}, duration: 0.6, ease: 'power2.inOut' }}, 0.1);
  hfShape(tl, '#s05-cur', 0.62, 'ibeam');
  hfClick(tl, '#s05-cur', {t_click}, 'ibeam');
  tl.set('#s05-caret', {{ opacity: 1 }}, {t_click + 0.05});
  tl.set('#s05-ph', {{ display: 'none' }}, {type_start});
  tl.set('#s05-caret', {{ display: 'none' }}, {type_start});
  tl.set('#s05-typed', {{ display: 'inline' }}, {type_start});
  tl.set('#s05-caret2', {{ opacity: 1 }}, {type_start});
  hfShape(tl, '#s05-cur', {type_start + 0.05}, 'arrow');
  tl.to('#s05-cur', {{ x: {field[0] + 240:.0f}, y: {field[1] + 170:.0f}, duration: 0.6, ease: 'power2.out' }}, {type_start + 0.05});
  var end = hfType(tl, document.getElementById('s05-typed'), {PROMPT!r}, {type_start}, {CPS});
  tl.to('#s05-cur', {{ x: {send[0]:.0f}, y: {send[1]:.0f}, duration: 0.5, ease: 'power2.inOut' }}, end + 0.08);
  hfShape(tl, '#s05-cur', end + 0.55, 'hand');
  tl.to('#s05-send', {{ backgroundColor: '#C9684A', duration: 0.1 }}, end + 0.55);
  hfClick(tl, '#s05-cur', end + 0.72, 'hand');
  tl.to('#s05-send', {{ scale: 0.9, duration: 0.08 }}, end + 0.72);
  tl.to('#s05-send', {{ scale: 1, backgroundColor: '@ACC@', duration: 0.14 }}, end + 0.8);
  tl.set('#s05-typed', {{ display: 'none' }}, end + 0.86);
  tl.set('#s05-ph', {{ display: 'inline' }}, end + 0.86);
  tl.set('#s05-caret2', {{ opacity: 0 }}, end + 0.86);
  tl.set('#s05-caret', {{ display: 'block', opacity: 1 }}, end + 0.86);
  tl.fromTo('#s05-cam', {{ scale: 1 }}, {{ scale: 1.05, duration: {b - a - 0.5:.2f}, ease: 'power1.inOut' }}, 0.5);
"""
    assert type_end + 0.95 < b - a, (type_end, b - a)
    ep.add("s05", a, b, css, body, js)


# =================================================================== s06 the answer streams
def s06_answer(ep, a, b, v):
    fmt = ep.fmt
    if v:
        Z, colw, col_top, win_h = 2.05, 440, 290, 330
    else:
        Z, colw, col_top, win_h = 2.0, 728, 160, 250
    W = fmt.W / Z
    cx = (W - colw) / 2
    pad = 16 if v else 56
    inner = f"""
        <div id="s06-win" class="a-win" style="left:{cx - pad:.2f}px;top:{col_top - 30}px;width:{colw + 2 * pad}px;height:{win_h}px"></div>
        <div id="s06-col" class="a-col" style="left:{cx:.2f}px;top:{col_top}px;width:{colw}px">
          {ui.user_message('s06-u', PROMPT, wrap=v)}
          {ui.answer('s06-ai', ANSWER)}
        </div>
"""
    css = f"""
#s06-cam {{ transform-origin: {fmt.cx}px {fmt.cy:.0f}px; }}
#s06-ai {{ margin-top: 14px; }}
"""
    body = f"""
    <div id="s06-cam" class="fill">{ui.appz('s06-z', fmt, Z, inner)}</div>
"""
    n0 = len(ANSWER[0].split())
    js = f"""
  tl.fromTo('#s06-z', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.25 }}, 0);
  tl.fromTo('#s06-u-bub', {{ opacity: 0, y: 50 }}, {{ opacity: 1, y: 0, duration: 0.45, ease: 'expo.out' }}, 0);
  hfStream(tl, '#s06-ai-p0', 0.4, 0.05);
  hfStream(tl, '#s06-ai-p1', {0.4 + n0 * 0.05 + 0.15:.2f}, 0.05);
  tl.fromTo('#s06-cam', {{ scale: 1 }}, {{ scale: 1.04, duration: {b - a:.2f}, ease: 'none' }}, 0);
"""
    ep.add("s06", a, b, css, body, js)


# =================================================================== s07 server: the stored row is ciphertext
def big_table_css(cid, v):
    px = 34 if v else 30
    return f"""
#{cid} .sb-td, #{cid} .sb-th, #{cid} .sb-th span, #{cid} .sb-btn, #{cid} .sb-tag {{ font-size: {px}px; }}
#{cid} .sb-th span {{ color: #889096; }}
#{cid} .sb-name {{ font-size: {px + 6}px; }}
#{cid} .sb-td {{ font-variant-ligatures: none; }}
"""


def viewer_css(cid, v):
    if not v:
        return f"#{cid} .ex-bar, #{cid} .ex-bar .sb-tag, #{cid} .ex-bar span {{ font-size: 30px !important; }}\n"
    return f"""
#{cid} .ex-body {{ font-size: 34px; line-height: 50px; padding: 26px 36px 30px; }}
#{cid} .ex-bar, #{cid} .ex-bar .sb-tag, #{cid} .ex-bar span {{ font-size: 34px !important; }}
#{cid} .ex-bar {{ height: 92px; }}
"""


def s07_server(ep, a, b, v, cs):
    fmt = ep.fmt
    rows_src = [(C["row_id"], C["envelope_text"], C["updated_at"])] + [
        (o["id"], o["payload"], o["updated_at"]) for o in C["others"]]
    cid = "s07-tb"
    if v:
        cols = [("id", "uuid", 300), ("encrypted_payload", "text", 640)]
        rows = [[esc(mask_uuid_short(r)), esc(p[:40])] for r, p, _ in rows_src]
        left, top = (fmt.W - (64 + 940 + 2)) / 2, 300
        card = ui.db_table(cid, "encrypted_chats", "public", cols, rows, mine=0, left=left, top=top, buttons=("Filter",))
        cx = left + 64 + 300
        selw = 642
        ex = dict(left=40, top=250, width=1000)
        lines, ltop, lsize = ["Our server stores", "only ciphertext."], 1250, 92
    else:
        cols = [("id", "uuid", 300), ("user_id", "uuid", 300), ("encrypted_payload", "text", 680), ("updated_at", "timestamptz", 420)]
        uid = esc(mask_uuid_short(C["user_id"]))
        rows = [[esc(mask_uuid_short(r)), uid, esc(p[:44]), esc(t)] for r, p, t in rows_src]
        left, top = (fmt.W - (64 + 1700 + 2)) / 2, 240
        card = ui.db_table(cid, "encrypted_chats", "public", cols, rows, mine=0, left=left, top=top)
        cx = left + 64 + 600
        selw = 682
        ex = dict(left=160, top=110, width=1600)
        lines, ltop, lsize = ["Our server stores only ciphertext."], 820, 92
    rh = 80
    sel = (f'<div class="sb-sel" id="s07-sel" style="left:{cx}px;top:{top + 92 + 72}px;'
           f'width:{selw}px;height:{rh}px"></div>')
    target = (cx + 300, top + 92 + 72 + 44)
    viewer = ui.envelope_viewer("s07-ex", "encrypted_payload", "text", "" if v else "row " + mask_uuid_short(C["row_id"]),
                                C["envelope"], ex["left"], ex["top"], ex["width"], icon="key")
    css = f"""
{big_table_css(cid, v)}
{viewer_css('s07-ex', v)}
#s07-ex {{ opacity: 0; }}
"""
    body = f"""
    <div id="s07-tw" class="fill">{card}{sel}</div>
    {viewer}
    {serif_lines('s07', lines, ltop, lsize)}
    {cursor('s07-cur', cs)}
"""
    js = f"""
  tl.fromTo('#{cid}', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.45, ease: 'expo.out' }}, 0);
  tl.fromTo('#{cid} .sb-tr', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.25, stagger: 0.06 }}, 0.1);
  tl.fromTo('#s07-cur', {{ x: {fmt.W - 200}, y: {fmt.H + 60} }}, {{ x: {target[0]:.0f}, y: {target[1]:.0f}, duration: 0.7, ease: 'power2.inOut' }}, 0.25);
  tl.to('#{cid}-r0', {{ backgroundColor: '#F1F3F5', duration: 0.15 }}, 0.85);
  hfClick(tl, '#s07-cur', 1.0);
  tl.to('#s07-sel', {{ opacity: 1, duration: 0.08 }}, 1.05);
  hfClick(tl, '#s07-cur', 1.22);
  tl.to('#s07-cur', {{ x: {fmt.W - 120}, y: {fmt.H + 80}, duration: 0.5, ease: 'power3.in' }}, 1.4);
  tl.to('#s07-tw', {{ opacity: 0, y: -40, duration: 0.3, ease: 'power2.in' }}, 1.4);
  tl.fromTo('#s07-ex', {{ opacity: 0, scale: 0.94, y: 60 }}, {{ opacity: 1, scale: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 1.5);
  tl.fromTo('#s07-ex-b .ex-l', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.18, stagger: 0.07 }}, 1.6);
  tl.fromTo('#s07-ex', {{ y: 0 }}, {{ y: -12, duration: {b - a - 2.1:.2f}, ease: 'none', immediateRender: false }}, 2.1);
  {''.join(f"hfReveal(tl, '#s07-l{i}', {2.4 + i * 0.35:.2f}, 0.08);" for i in range(len(lines)))}
"""
    ep.add("s07", a, b, css, body, js)


# =================================================================== s08 brown block: who holds the key? me.
def s08_block(ep, a, b, v):
    fmt = ep.fmt
    if v:
        lock, lock_y = 104, 300
        q = dict(lines=["Who holds the key?"], top=450, size=68)
        me = dict(top=560, size=230)
        claim = dict(lines=["Encrypted on", "your device.", "Your key never", "leaves it."], top=880, size=90)
    else:
        lock, lock_y = 92, 120
        q = dict(lines=["Who holds the key?"], top=250, size=64)
        me = dict(top=340, size=210)
        claim = dict(lines=["Encrypted on your device.", "Your key never leaves it."], top=650, size=84)
    css = f"""
#s08-bg {{ background: @BROWN@; }}
#s08-all {{ transform-origin: {fmt.cx}px {fmt.cy}px; }}
#s08-lock {{ position: absolute; left: {(fmt.W - lock) / 2:.0f}px; top: {lock_y}px; width: {lock}px; height: {lock}px;
  border-radius: 50%; background: @CANVAS@; color: @BROWN@; display: flex; align-items: center; justify-content: center; }}
#s08-me {{ top: {me['top']}px; font-size: {me['size']}px; line-height: {round(me['size'] * 1.1)}px; color: @CANVAS@; }}
#s08-q .card-line {{ opacity: 0.78; }}
"""
    body = f"""
    <div id="s08-bg" class="fill"></div>
    <div id="s08-all" class="fill">
      <div id="s08-lock">{hi('h-lock', lock * 0.58)}</div>
      <div id="s08-q">{serif_lines('s08q', q['lines'], q['top'], q['size'], '@CANVAS@')}</div>
      <div class="card-line serif" id="s08-me">Me.</div>
      {serif_lines('s08c', claim['lines'], claim['top'], claim['size'], '@CANVAS@')}
    </div>
"""
    js = f"""
  tl.fromTo('#s08-all', {{ scale: 1.0 }}, {{ scale: 1.03, duration: {b - a:.2f}, ease: 'none' }}, 0);
  tl.fromTo('#s08-lock', {{ opacity: 0, y: 24, scale: 0.7 }}, {{ opacity: 1, y: 0, scale: 1, duration: 0.45, ease: 'back.out(1.5)' }}, 0.05);
  hfReveal(tl, '#s08q-l0', 0.2);
  tl.fromTo('#s08-me', {{ opacity: 0, scale: 0.9, y: 20 }}, {{ opacity: 1, scale: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 1.15);
  {''.join(f"hfReveal(tl, '#s08c-l{i}', {2.2 + i * 0.3:.2f});" for i in range(len(claim['lines'])))}
"""
    ep.add("s08", a, b, css, body, js)


if __name__ == "__main__":
    which = sys.argv[1:] or ["16x9", "9x16"]
    if "16x9" in which:
        build(LANDSCAPE, VIDEOS / "chuk-25-open-office")
    if "9x16" in which:
        build(VERTICAL, VIDEOS / "chuk-25-open-office-vertical")
