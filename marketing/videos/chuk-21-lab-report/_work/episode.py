#!/usr/bin/env python3
"""Episode 21 "lab-report" ("Who holds the key?", wave 2): the spec and the scene code.

Story (SERIES-PRIVACY.md, Wave 2 row 21, shared s01-s07 pattern):
  s01 canvas hook: a lab sheet, the pen circles "4.9 H" and "0.4 – 4.0", writes a "?".
      A sticky note with the doctor's date, weeks away.
  s02 card: the situation in one line.
  s03 the real app: the photo of the sheet is dropped into the composer, the prompt is typed
      and sent.  s03b the answer streams (photo above the coral bubble).
  s04 card: "So who has all this now?"
  s05 server view: Supabase Storage, images/<uid>/ with `.enc` objects only; the newest is
      opened: its whole content is the encryptBytes envelope (real ciphertext of the photo).
  s06 brown block: "Who holds the key?" "You." + the claim line.
  s07 end card.
Claim (PRIVACY_CLAIMS.md, Files and images, may say): your photos, scans and files are
encrypted on your device before they are stored; Storage only holds .enc ciphertext.
Never "the server never sees your files" (the model gets the photo to answer), never
"nobody reads it", never "end-to-end".

Builds both formats from one spec:
  ../chuk-21-lab-report/            16:9 1920x1080 (X post)
  ../chuk-21-lab-report-vertical/   9:16 1080x1920 (Reel, re-laid out, not cropped)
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
from chukvid.cipher import human_bytes, mask_uuid_short  # noqa: E402
from chukvid.core import cursor, esc  # noqa: E402
import pieces  # noqa: E402
from story import ANSWER, FILE_NAME, PROMPT  # noqa: E402

MUSIC = VIDEOS.parent / "_shared/music/s2-sky-falling-45s.wav"
DUR = 45.0
C = json.loads((HERE / "cipher.json").read_text())
INK = json.loads((HERE / "gen/ink.json").read_text())
ENV = C["envelope"]
CT = ENV["ciphertext"]
SHEET = "assets/img/lab-sheet.png"
IMG = "assets/img/lab-photo.jpg"
JPG_SIZE = human_bytes(C["jpg_bytes"])          # what the attachment card shows
OBJ_SIZE = human_bytes(C["object_bytes"])       # the .enc object in Storage
STEPS = [("h-bulb", "User shares a thyroid result and asks what TSH 4.9 means.", None)]

# ------------------------------------------------------------------ cuts on the beat grid
# s2-sky-falling-45s: 122.6 BPM, beat 0.49 s (same edit as episodes 10, 14, 17). The drop
# at 27.48 opens the stored object. Rough targets, snapped to beats with strength >= 0.4.
TARGETS = [4.18, 7.12, 13.98, 21.36, 24.75, 31.41, 38.24]


def build(fmt, folder):
    ep = Episode(folder, fmt, DUR, MUSIC, extra_css=ui.ALL_CSS + pieces.PIECES_CSS)
    ep.asset(HERE / "gen/lab-sheet.png", "img/lab-sheet.png")
    ep.asset(HERE / "gen/lab-photo.jpg", "img/lab-photo.jpg")
    ep.write()                                   # scaffold first: `beats` needs the music in place
    grid = beats.ensure(folder)
    cut = beats.cuts(TARGETS, grid, DUR, strong=0.4)
    v = fmt.vertical
    cs = 1.3 if v else 1.0                       # cursor scale

    s01_sheet(ep, cut[0], cut[1], v)
    scenes.card(ep, "s02", cut[1], cut[2],
                ["The results", "are in.", "The appointment", "is weeks away."] if v
                else ["The results are in.", "The appointment is weeks away."], size=100 if v else None)
    s03_drop(ep, cut[2], cut[3], v, cs)
    s03b_answer(ep, cut[3], cut[4], v)
    scenes.card(ep, "s04", cut[4], cut[5], ["So who has", "all this now?"] if v else ["So who has all this now?"])
    s05_storage(ep, cut[5], cut[6], v, cs)
    s06_block(ep, cut[6], cut[7], v)
    scenes.end_card(ep, "s07", cut[7], DUR)
    ep.write()
    ep.report()
    return ep


def serif_lines(cid, lines, top, size, color="@INK@", lh_f=1.1):
    lh = round(size * lh_f)
    return "".join(f'<div class="card-line serif" id="{cid}-l{i}" style="top:{top + i * lh}px;font-size:{size}px;'
                   f'line-height:{lh}px;color:{color}">{esc(t)}</div>' for i, t in enumerate(lines))


# =================================================================== s01 the lab sheet, values circled (hook)
STICKY = ["Doctor", "6 January", "9:30"]


def s01_sheet(ep, a, b, v):
    fmt = ep.fmt
    if v:
        sc, left, top, rot = 0.744, 90, 262, -2.0
        st = dict(x=690, y=1250, s=290, r=5, fs=[44, 50, 44])
    else:
        sc, left, top, rot = 0.58, 400, 40, -2.5
        st = dict(x=1250, y=330, s=360, r=4, fs=[62, 74, 62])
    w, h = round(pieces.PAPER_W * sc), round(pieces.PAPER_H * sc)
    loops = "".join(f'<path class="pen" id="s01-p{i}" pathLength="1" d="{d}" style="stroke-width:6px"/>'
                    for i, d in enumerate(INK["loops"]))
    qd, (qx, qy, qr) = INK["query"]
    svg = (f'<svg viewBox="0 0 {pieces.PAPER_W} {pieces.PAPER_H}">{loops}'
           f'<path class="pen" id="s01-q" pathLength="1" d="{qd}" style="stroke-width:6px"/>'
           f'<circle class="pendot" id="s01-qd" cx="{qx}" cy="{qy}" r="{qr}"/></svg>')
    # sticky note: generic paper square, Newsreader like the other hook paper of the series
    sy, sl = 0, []
    for i, (t, f) in enumerate(zip(STICKY, st["fs"])):
        sl.append(f'<div class="serif" style="position:absolute;left:0;right:0;top:{sy}px;text-align:center;white-space:nowrap;'
                  f'font-size:{f}px;line-height:{round(f * 1.25)}px;color:@INK@">{esc(t)}</div>')
        sy += round(f * 1.25)
    pad_top = (st["s"] - sy) / 2
    # push-in towards the circled row
    row = INK["boxes"]["row"]
    ox, oy = left + (row[0] + row[2] * 0.45) * sc, top + (row[1] + row[3] / 2) * sc
    css = f"""
#s01-all {{ transform-origin: {ox:.0f}px {oy:.0f}px; }}
#s01-lab {{ left: {left}px; top: {top}px; width: {w}px; height: {h}px; transform: rotate({rot}deg); }}
#s01-st {{ position: absolute; left: {st['x']}px; top: {st['y']}px; width: {st['s']}px; height: {st['s']}px; transform: rotate({st['r']}deg);
  background: linear-gradient(170deg, #F2E3AE 0%, #EBD89C 100%); box-shadow: 0 16px 22px -12px rgba(0,0,0,0.3); }}
#s01-st-in {{ position: absolute; left: 0; right: 0; top: {pad_top:.0f}px; }}
.pen {{ stroke-dasharray: 1; stroke-dashoffset: 1; }}
"""
    body = f"""
    <div id="s01-all" class="fill">
      <div class="lab" id="s01-lab"><img src="{SHEET}" alt="">{svg}</div>
      <div id="s01-st"><div id="s01-st-in">{"".join(sl)}</div></div>
    </div>
"""
    js = f"""
  tl.fromTo('#s01-lab', {{ y: 24, rotation: {rot * 1.6:.1f} }}, {{ y: 0, rotation: {rot}, duration: 0.8, ease: 'expo.out' }}, 0);
  tl.fromTo('#s01-st', {{ opacity: 1, y: 40, rotation: {st['r'] * 2.5} }}, {{ opacity: 1, y: 0, rotation: {st['r']}, duration: 0.55, ease: 'expo.out' }}, 0.3);
  tl.set('#s01-qd', {{ opacity: 0 }}, 0);
  tl.to('#s01-p0', {{ strokeDashoffset: 0, duration: 0.6, ease: 'power1.inOut' }}, 0.7);
  tl.to('#s01-p1', {{ strokeDashoffset: 0, duration: 0.6, ease: 'power1.inOut' }}, 1.45);
  tl.to('#s01-q', {{ strokeDashoffset: 0, duration: 0.35, ease: 'power1.inOut' }}, 2.2);
  tl.set('#s01-qd', {{ opacity: 1 }}, 2.62);
  tl.fromTo('#s01-all', {{ scale: 1 }}, {{ scale: 1.05, duration: {b - a:.2f}, ease: 'none' }}, 0);
"""
    ep.add("s01", a, b, css, body, js)


# =================================================================== s03 drop the photo into the composer, ask
def s03_drop(ep, a, b, v, cs):
    """Episode 09's drop scene (drag a photo from the canvas into the real composer)."""
    fmt = ep.fmt
    if v:
        Z = 1.9
        win = dict(left=24, top=400, w=520, h=400)   # app px inside the zoom box
        cw = 460
        tile = dict(x=405, y=250, w=270, h=360)      # video px on the canvas
        cap_sz = 30
    else:
        Z = 2.0
        win = dict(left=270, top=60, w=640, h=420)
        cw = 560
        tile = dict(x=110, y=330, w=270, h=360)
        cap_sz = 28
    H = fmt.H / Z
    cl = win["left"] + (win["w"] - cw) / 2
    comp_bottom_y = win["top"] + win["h"] - 44            # app px, the composer's bottom edge
    bottom = H - comp_bottom_y
    comp_top_att = comp_bottom_y - 198                    # composer height with one image row
    field = ((cl + 2 + 14 + 6) * Z, (comp_top_att + 106 + 14) * Z)
    send = ((cl + cw - 2 - 14 - 22) * Z, (comp_top_att + 2 + 14 + 18) * Z)
    over_h = comp_bottom_y - 135 - win["top"]             # message area above the (empty) composer
    drop_pt = ((win["left"] + win["w"] / 2) * Z, (win["top"] + over_h / 2 + 70) * Z)
    tcx, tcy = tile["x"] + tile["w"] / 2, tile["y"] + tile["h"] / 2
    gw, gh = round(tile["w"] * 0.55), round(tile["h"] * 0.55)
    att = ui.attach_card("s03-card", IMG, JPG_SIZE)
    inner = f"""
        <div id="s03-win" class="a-win" style="left:{win['left']}px;top:{win['top']}px;width:{win['w']}px;height:{win['h']}px">
          <div id="s03-drop" class="fill" style="opacity:0">{ui.drop_overlay('s03-dov', over_h)}</div>
        </div>
        {ui.composer('s03', cw, cl, bottom=bottom, attach=att)}
        {ui.disclaimer('s03-disc', comp_bottom_y + 8)}
"""
    css = f"""
#s03-cam {{ transform-origin: {drop_pt[0]:.0f}px {drop_pt[1]:.0f}px; }}
#s03-tile {{ left: {tile['x']}px; top: {tile['y']}px; width: {tile['w']}px; height: {tile['h']}px; }}
#s03-tcap {{ left: {tile['x'] - 80}px; width: {tile['w'] + 160}px; top: {tile['y'] + tile['h'] + 22}px; font-size: {cap_sz}px; }}
#s03-ghost {{ left: 0; top: 0; width: {gw}px; height: {gh}px; opacity: 0; z-index: 50; border-radius: 10px; }}
#s03-comp {{ z-index: 3; }}
"""
    body = f"""
    <div id="s03-cam" class="fill">
      <div class="photo" id="s03-tile"><img src="{IMG}" alt=""></div>
      <div class="pcap" id="s03-tcap">{FILE_NAME}</div>
      {ui.appz('s03-z', fmt, Z, inner)}
      <div class="photo" id="s03-ghost"><img src="{IMG}" alt=""></div>
      {cursor('s03-cur', cs)}
    </div>
"""
    gx, gy = -gw * 0.3, -gh * 0.15
    type_start = 3.65
    type_end = type_start + len(PROMPT) / 18
    js = f"""
  tl.fromTo('#s03-z', {{ opacity: 0, y: 24 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  tl.fromTo('#s03-tile', {{ rotation: -3, opacity: 0, y: 30 }}, {{ rotation: -3, opacity: 1, y: 0, duration: 0.45, ease: 'expo.out' }}, 0);
  tl.fromTo('#s03-tcap', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.3 }}, 0.1);
  tl.set('#s03-caret', {{ opacity: 0 }}, 0);
  tl.fromTo('#s03-cur', {{ x: {tcx - 140:.0f}, y: {fmt.H + 60} }}, {{ x: {tcx:.0f}, y: {tcy:.0f}, duration: 0.75, ease: 'power2.inOut' }}, 0.2);
  hfShape(tl, '#s03-cur', 0.85, 'hand');
  hfClick(tl, '#s03-cur', 1.0, 'hand');
  tl.to('#s03-tile', {{ opacity: 0.45, duration: 0.15 }}, 1.05);
  tl.fromTo('#s03-ghost', {{ x: {tcx + gx:.0f}, y: {tcy + gy:.0f}, rotation: -3, opacity: 0 }}, {{ opacity: 0.92, duration: 0.12 }}, 1.05);
  tl.to('#s03-cur', {{ x: {drop_pt[0]:.0f}, y: {drop_pt[1]:.0f}, duration: 1.25, ease: 'power2.inOut' }}, 1.12);
  tl.to('#s03-ghost', {{ x: {drop_pt[0] + gx:.0f}, y: {drop_pt[1] + gy:.0f}, rotation: 0, duration: 1.25, ease: 'power2.inOut' }}, 1.12);
  tl.to('#s03-drop', {{ opacity: 1, duration: 0.15 }}, 1.45);
  tl.fromTo('#s03-dov-card', {{ scale: 0.96 }}, {{ scale: 1, duration: 0.25, ease: 'power2.out' }}, 1.45);
  hfClick(tl, '#s03-cur', 2.45, 'hand');
  tl.to('#s03-ghost', {{ opacity: 0, scale: 0.6, duration: 0.18, ease: 'power2.in' }}, 2.50);
  tl.to('#s03-drop', {{ opacity: 0, duration: 0.15 }}, 2.52);
  tl.to('#s03-tile', {{ opacity: 1, duration: 0.2 }}, 2.52);
  tl.set('#s03-att', {{ display: 'flex' }}, 2.55);
  tl.fromTo('#s03-card', {{ opacity: 0, scale: 0.7 }}, {{ opacity: 1, scale: 1, duration: 0.3, ease: 'back.out(1.6)' }}, 2.55);
  hfShape(tl, '#s03-cur', 2.65, 'arrow');
  tl.to('#s03-cur', {{ x: {field[0]:.0f}, y: {field[1]:.0f}, duration: 0.6, ease: 'power2.inOut' }}, 2.70);
  hfShape(tl, '#s03-cur', 3.15, 'ibeam');
  hfClick(tl, '#s03-cur', 3.35, 'ibeam');
  tl.set('#s03-caret', {{ opacity: 1 }}, 3.40);
  tl.set('#s03-ph', {{ display: 'none' }}, {type_start});
  tl.set('#s03-caret', {{ display: 'none' }}, {type_start});
  tl.set('#s03-typed', {{ display: 'inline' }}, {type_start});
  tl.set('#s03-caret2', {{ opacity: 1 }}, {type_start});
  hfShape(tl, '#s03-cur', {type_start + 0.05}, 'arrow');
  tl.to('#s03-cur', {{ x: {drop_pt[0] + 260:.0f}, y: {drop_pt[1] - 40:.0f}, duration: 0.6, ease: 'power2.out' }}, {type_start + 0.05});
  var end = hfType(tl, document.getElementById('s03-typed'), {PROMPT!r}, {type_start}, 18);
  tl.to('#s03-cur', {{ x: {send[0]:.0f}, y: {send[1]:.0f}, duration: 0.7, ease: 'power2.inOut' }}, end + 0.12);
  hfShape(tl, '#s03-cur', end + 0.75, 'hand');
  tl.to('#s03-send', {{ backgroundColor: '#C9684A', duration: 0.1 }}, end + 0.75);
  hfClick(tl, '#s03-cur', end + 0.95, 'hand');
  tl.to('#s03-send', {{ scale: 0.9, duration: 0.08 }}, end + 0.95);
  tl.to('#s03-send', {{ scale: 1, backgroundColor: '@ACC@', duration: 0.14 }}, end + 1.03);
  tl.set('#s03-typed', {{ display: 'none' }}, end + 1.1);
  tl.set('#s03-att', {{ display: 'none' }}, end + 1.1);
  tl.set('#s03-ph', {{ display: 'inline' }}, end + 1.1);
  tl.set('#s03-caret2', {{ opacity: 0 }}, end + 1.1);
  tl.set('#s03-caret', {{ display: 'block', opacity: 1 }}, end + 1.1);
  tl.fromTo('#s03-cam', {{ scale: 1 }}, {{ scale: 1.05, duration: {b - a - 2.6:.2f}, ease: 'power1.inOut' }}, 2.6);
"""
    assert type_end + 1.2 < b - a, (type_end, b - a)
    ep.add("s03", a, b, css, body, js)


# =================================================================== s03b the answer streams
def s03b_answer(ep, a, b, v):
    fmt = ep.fmt
    if v:
        Z, colw, img, col_top, pan = 2.2, 440, 220, 118, 0
    else:
        Z, colw, img, col_top, pan = 2.0, 728, 262, 66, -200
    W = fmt.W / Z
    cx = (W - colw) / 2
    win_top = col_top - 30
    win_h = 640 if v else 570
    wtl, wend = ui.worked_js("s3b", 0.95, len(STEPS))
    inner = f"""
        <div id="s3b-win" class="a-win" style="left:{cx - (16 if v else 56):.2f}px;top:{win_top}px;width:{colw + (32 if v else 112)}px;height:{win_h}px"></div>
        <div id="s3b-col" class="a-col" style="left:{cx:.2f}px;top:{col_top}px;width:{colw}px">
          {ui.user_message('s3b-u', PROMPT, image=IMG, img_size=img)}
          {ui.worked('s3b', 3, STEPS)}
          {ui.answer('s3b-ai', ANSWER)}
        </div>
"""
    stag = 0.07
    t = wend + 0.35
    streams = []
    for i, p in enumerate(ANSWER):
        streams.append(f"hfStream(tl, '#s3b-ai-p{i}', {t:.2f}, {stag});")
        t += len(p.split()) * stag + 0.12
    stream_end = t
    assert stream_end + 1.0 < b - a, (stream_end, b - a)
    ox, oy = (fmt.cx if v else (cx + colw * 0.4) * Z), fmt.cy + (140 if v else 120)
    css = f"""
#s3b-cam {{ transform-origin: {ox:.0f}px {oy:.0f}px; }}
"""
    body = f"""
    <div id="s3b-cam" class="fill" data-layout-allow-overflow>
      <div id="s3b-pan" class="fill">{ui.appz('s3b-z', fmt, Z, inner)}</div>
    </div>
"""
    js = f"""
  tl.fromTo('#s3b-z', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.3 }}, 0);
  tl.fromTo('#s3b-u-img', {{ opacity: 0, y: 50 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  tl.fromTo('#s3b-u-bub', {{ opacity: 0, y: 50 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0.08);
  {wtl}
  {"" if not pan else f"tl.fromTo('#s3b-pan', {{ y: 0 }}, {{ y: {pan}, duration: 1.3, ease: 'power2.inOut' }}, 1.1);"}
  {chr(10).join('  ' + s for s in streams)}
  tl.fromTo('#s3b-cam', {{ scale: 1 }}, {{ scale: {1.03 if v else 1.05}, duration: {b - a - 2.4:.2f}, ease: 'power1.inOut' }}, 2.4);
"""
    ep.add("s03b", a, b, css, body, js)


# =================================================================== s05 Storage: only .enc objects, the newest opened
def s05_storage(ep, a, b, v, cs):
    fmt = ep.fmt
    uid_label = mask_uuid_short(C["user_id"])
    rows_src = [(C["object"], C["object_bytes"], C["modified"])] + [
        (o["name"], o["bytes"], o["modified"]) for o in C["others"]]

    def short(n):  # 9:16 shows the middle of the uuid elided, keeps the .enc ending
        stem, _, ext = n.partition(".")
        return stem[:13] + "…" + stem[-4:] + "." + ext

    if v:
        cols = [("Name", 640), ("Size", 358)]
        rows = [[short(n), human_bytes(s)] for n, s, _ in rows_src]
        row_h = 92
        left, top = 40, round(fmt.cy - (92 + 64 + 5 * row_h) / 2)
        ex = dict(left=40, top=360, width=1000, ct=51 * 6 - 22)
        line_top, lines, lsize = 1220, ["Your scan,", "as we store it."], 100
    else:
        cols = [("Name", 820), ("Size", 190), ("Type", 380), ("Last modified", 290)]
        rows = [[n, human_bytes(s), "application/octet-stream", m] for n, s, m in rows_src]
        left, top = 120, 250
        row_h = 80
        ex = dict(left=160, top=130, width=1600, ct=84 * 4 - 20)
        line_top, lines, lsize = 846, ["Your scan, as we store it."], 96
    card = ui.storage_list("s05-st", "images", uid_label, cols, rows, mine=0, left=left, top=top)
    more = f"+ {len(CT) - ex['ct']:,} more characters"
    viewer = ui.envelope_viewer("s05-ex", short(C["object"]) if v else C["object"],
                                "octet-stream" if v else "application/octet-stream",
                                OBJ_SIZE, ENV, ex["left"], ex["top"], ex["width"], ct_chars=ex["ct"], more=more, icon="file")
    name_y = top + 92 + 64 + row_h / 2
    t_open = 2.65                                 # lands on the drop (27.48 s)
    css = f"""
#s05-st .st-row:not(.st-head) {{ height: {row_h}px; }}
{'#s05-st .st-name { font-size: 28px; } #s05-st .st-dim { font-size: 28px; }' if v else ''}
#s05-ex {{ opacity: 0; }}
#s05-sel {{ left: {left}px; top: {top + 92 + 64}px; width: {sum(w for _, w in cols) + 2}px; height: {row_h}px; }}
"""
    body = f"""
    <div id="s05-stw" class="fill">{card}<div class="sb-sel" id="s05-sel"></div></div>
    {viewer}
    {serif_lines('s05', lines, line_top, lsize)}
    {cursor('s05-cur', cs)}
"""
    js = f"""
  tl.fromTo('#s05-st', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.55, ease: 'expo.out' }}, 0);
  tl.fromTo('#s05-st .st-row', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.3, stagger: 0.07 }}, 0.12);
  tl.fromTo('#s05-cur', {{ x: {fmt.W - 200}, y: {fmt.H + 60} }}, {{ x: {left + (260 if v else 420)}, y: {name_y + 14:.0f}, duration: 0.9, ease: 'power2.inOut' }}, 0.75);
  tl.to('#s05-st-r0', {{ backgroundColor: '#F1F3F5', duration: 0.15 }}, 1.6);
  hfClick(tl, '#s05-cur', 1.95);
  tl.to('#s05-sel', {{ opacity: 1, duration: 0.08 }}, 2.0);
  hfClick(tl, '#s05-cur', 2.25);
  tl.to('#s05-cur', {{ x: {fmt.W - 120}, y: {fmt.H + 80}, duration: 0.55, ease: 'power3.in' }}, {t_open - 0.2:.2f});
  tl.to('#s05-stw', {{ opacity: 0, y: -40, duration: 0.3, ease: 'power2.in' }}, {t_open - 0.25:.2f});
  tl.fromTo('#s05-ex', {{ opacity: 0, scale: 0.94, y: 60 }}, {{ opacity: 1, scale: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, {t_open:.2f});
  tl.fromTo('#s05-ex-b .ex-l', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.18, stagger: 0.07 }}, {t_open + 0.12:.2f});
  tl.fromTo('#s05-ex', {{ y: 0 }}, {{ y: -12, duration: {b - a - t_open - 0.6:.2f}, ease: 'none', immediateRender: false }}, {t_open + 0.6:.2f});
  {''.join(f"hfReveal(tl, '#s05-l{i}', {t_open + 1.1 + i * 0.4:.2f}, 0.08);" for i in range(len(lines)))}
"""
    ep.add("s05", a, b, css, body, js)


# =================================================================== s06 brown block: who holds the key?
def s06_block(ep, a, b, v):
    fmt = ep.fmt
    if v:
        q, qtop, qsize = ["Who holds", "the key?"], 360, 112
        you_top, you_size = 650, 260
        claim, ctop, csize = ["Your photos, scans", "and files are encrypted", "on your device before",
                              "they are stored."], 1070, 64
    else:
        q, qtop, qsize = ["Who holds the key?"], 170, 100
        you_top, you_size = 315, 230
        claim, ctop, csize = ["Your photos, scans and files", "are encrypted on your device",
                              "before they are stored."], 640, 60
    css = f"""
#s06-bg {{ background: @BROWN@; }}
#s06-all {{ transform-origin: {fmt.cx}px {fmt.cy}px; }}
#s06-you {{ top: {you_top}px; font-size: {you_size}px; line-height: {round(you_size * 1.1)}px; color: @CANVAS@; transform-origin: 50% 60%; }}
"""
    body = f"""
    <div id="s06-bg" class="fill"></div>
    <div id="s06-all" class="fill">
      {serif_lines('s06-q', q, qtop, qsize, '@CANVAS@')}
      <div class="card-line serif" id="s06-you">You.</div>
      {serif_lines('s06-c', claim, ctop, csize, '@TAN@', 1.22)}
    </div>
"""
    js = [f"tl.fromTo('#s06-all', {{ scale: 1 }}, {{ scale: 1.035, duration: {b - a:.2f}, ease: 'none' }}, 0);"]
    for i in range(len(q)):
        js.append(f"hfReveal(tl, '#s06-q-l{i}', {0.15 + i * 0.35:.2f});")
    js.append("tl.fromTo('#s06-you', { opacity: 0, scale: 0.86, y: 30 }, { opacity: 1, scale: 1, y: 0, duration: 0.55, ease: 'back.out(1.6)' }, 1.45);")
    for i in range(len(claim)):
        js.append(f"hfReveal(tl, '#s06-c-l{i}', {2.5 + i * 0.4:.2f}, 0.07);")
    ep.add("s06", a, b, css, body, "\n  ".join(js))


if __name__ == "__main__":
    which = sys.argv[1:] or ["16x9", "9x16"]
    if "16x9" in which:
        build(LANDSCAPE, VIDEOS / "chuk-21-lab-report")
    if "9x16" in which:
        build(VERTICAL, VIDEOS / "chuk-21-lab-report-vertical")
