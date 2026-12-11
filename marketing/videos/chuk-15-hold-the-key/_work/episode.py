#!/usr/bin/env python3
"""Episode 15 "hold-the-key": the hero film. The spec and the episode-only scene code.

Story (SERIES-PRIVACY.md, Wave 2, "Hero film 15"; marketing/PLAN.md "Heldenfilm"):
"You had questions you never typed." The real composer, four times: a question is typed
and deleted before it is sent (health, money, marriage, company). "So you kept them."
"What are you waiting for now?" One question is typed and sent, the real answer streams.
Cut: the stored chat row in encrypted_chats, sealed (real seal_chat ciphertext). Brown
block: "Encrypted on your device. / The key never leaves it." Tan: "You hold the key."
End card.
Claims (PRIVACY_CLAIMS.md, may say): Chats: encrypted on your device before we store
them, our server stores only ciphertext. Key: your key never leaves your device.
Never said: "nobody can read it", "end-to-end", "not even we" (the request to the model
runs in plain text).

Builds both formats from one spec:
  ../chuk-15-hold-the-key/            16:9 1920x1080 (X post)
  ../chuk-15-hold-the-key-vertical/   9:16 1080x1920 (Reel, re-laid out, not cropped)
Run (once): python3 _work/make_assets.py   then: python3 _work/episode.py
"""
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
PROJ = HERE.parent
VIDEOS = PROJ.parent
sys.path.insert(0, str(VIDEOS / "_lib"))

from chukvid import LANDSCAPE, VERTICAL, Episode, beats, scenes, ui  # noqa: E402
from chukvid.cipher import mask_uuid  # noqa: E402
from chukvid.core import cursor, esc, hi  # noqa: E402

sys.path.insert(0, str(HERE))
import pieces  # noqa: E402

MUSIC = VIDEOS.parent / "_shared/music/s3-english-garden-45s.wav"
DUR = 45.0
C = json.loads((HERE / "cipher.json").read_text())
ENV = C["envelope"]
CT = ENV["ciphertext"]
DELETED = C["deleted"]
LABELS = ["Your health.", "Your money.", "Your marriage.", "Your company."]
PROMPT = C["prompt"]
ANSWER = C["answer"]
STEPS = [("h-bulb", "User asks whether a lump is a concern.", None)]

# ------------------------------------------------------------------ cuts on the beat grid
# 117 BPM, beat 0.51 s. The track lifts at 18.45 (strength 1.0): "What are you waiting
# for now?" lands there. It rings out after ~38 s under the end card.
TARGETS = [3.06, 16.36, 18.45, 21.0, 25.11, 30.21, 35.33, 38.41, 40.47]

CPS = 18          # typing speed of the series


def build(fmt, folder):
    ep = Episode(folder, fmt, DUR, MUSIC, extra_css=ui.ALL_CSS + pieces.CSS)
    ep.write()                                   # scaffold first: `beats` needs the music in place
    grid = beats.ensure(folder)
    cut = beats.cuts(TARGETS, grid, DUR, strong=0.4)
    v = fmt.vertical
    cs = 1.3 if v else 1.0

    scenes.card(ep, "s01", cut[0], cut[1],
                ["You had", "questions you", "never typed."] if v else ["You had questions", "you never typed."])
    s02_unsent(ep, cut[1], cut[2], v, cs)
    scenes.card(ep, "s03", cut[2], cut[3], ["So you", "kept them."] if v else ["So you kept them."])
    scenes.card(ep, "s04", cut[3], cut[4],
                ["What are you", "waiting", "for now?"] if v else ["What are you", "waiting for now?"])
    s05_send(ep, cut[4], cut[5], v, cs)
    s06_answer(ep, cut[5], cut[6], v)
    s07_row(ep, cut[6], cut[7], v, cs)
    s08_block(ep, cut[7], cut[8], v)
    scenes.card(ep, "s09", cut[8], cut[9], ["You hold", "the key."] if v else ["You hold the key."], bg="@TAN@")
    scenes.end_card(ep, "s10", cut[9], DUR)
    ep.write()
    ep.report()
    return ep


# =================================================================== the composer shot (08's window piece)
def geom(fmt, v):
    """Zoom, composer width/left/top (app px) and the window around it."""
    if v:
        Z, cw, pad_x, pad_y = 2.1, 450, 10, 40
    else:
        Z, cw, pad_x, pad_y = 2.2, 608, 46, 44
    W, H = fmt.W / Z, fmt.H / Z
    cx = (W - cw) / 2
    cy = (fmt.cy / Z) - 158 / 2 + (40 if v else 0)
    return dict(Z=Z, W=W, H=H, cw=cw, cx=cx, cy=cy, pad_x=pad_x, pad_y=pad_y)


def composer_piece(pid, g, n_q):
    comp = pieces.composer_multi(pid, g["cw"], g["cx"], g["cy"], n_q)
    return f"""
        <div id="{pid}-win" class="a-win" style="left:{g['cx'] - g['pad_x']:.2f}px;top:{g['cy'] - g['pad_y']:.2f}px;width:{g['cw'] + 2 * g['pad_x']}px;height:{158 + 2 * g['pad_y'] - 10}px"></div>
        {comp}
        {ui.disclaimer(pid + '-disc', g['cy'] + 135 + 8)}
"""


# =================================================================== s02 four questions, typed and deleted
def s02_unsent(ep, a, b, v, cs):
    fmt = ep.fmt
    g = geom(fmt, v)
    Z = g["Z"]
    inner = composer_piece("s02", g, len(DELETED))
    lsize = 92 if v else 84
    label_y = (g["cy"] - g["pad_y"]) * Z - lsize * 1.12 - (70 if v else 50)
    labels = "".join(f'<div class="card-line serif s02-lab" id="s02-lab{i}" style="top:{label_y:.0f}px;font-size:{lsize}px;'
                     f'line-height:{round(lsize * 1.12)}px">{esc(t)}</div>' for i, t in enumerate(LABELS))
    field = ((g["cx"] + 2 + 14 + 60) * Z, (g["cy"] + 2 + 14 + 16) * Z)
    rest = (field[0] + (380 if v else 760), field[1] + (330 if v else 300))
    css = f"""
#s02-cam {{ transform-origin: {fmt.cx}px {(g['cy'] + 70) * Z:.0f}px; }}
.s02-lab {{ opacity: 0; }}
"""
    body = f"""
    <div id="s02-cam" class="fill">
      {labels}
      {ui.appz('s02-z', fmt, Z, inner)}
      {cursor('s02-cur', cs)}
    </div>
"""
    js = [f"""
  tl.fromTo('#s02-z', {{ opacity: 0, y: 24 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  tl.fromTo('#s02-cam', {{ scale: 1 }}, {{ scale: {1.03 if v else 1.06}, duration: {b - a:.2f}, ease: 'none' }}, 0);
  tl.set('#s02-caret', {{ opacity: 0 }}, 0);
  tl.fromTo('#s02-cur', {{ x: {fmt.W - 200}, y: {fmt.H + 60} }}, {{ x: {field[0]:.0f}, y: {field[1]:.0f}, duration: 0.8, ease: 'power2.inOut' }}, 0.2);
  hfShape(tl, '#s02-cur', 0.85, 'ibeam');
  hfClick(tl, '#s02-cur', 1.0, 'ibeam');
  tl.set('#s02-caret', {{ opacity: 1 }}, 1.05);
  hfShape(tl, '#s02-cur', 1.3, 'arrow');
  tl.to('#s02-cur', {{ x: {rest[0]:.0f}, y: {rest[1]:.0f}, duration: 0.6, ease: 'power2.out' }}, 1.3);
"""]
    t = 1.4
    for i, q in enumerate(DELETED):
        typed_end = t + len(q) / CPS
        sel = typed_end + 0.4
        gone = sel + 0.3
        js.append(f"""
  // question {i}: {LABELS[i]}
  {f"tl.to('#s02-lab{i - 1}', {{ opacity: 0, y: -10, duration: 0.2 }}, {t - 0.25:.2f});" if i else ""}
  tl.fromTo('#s02-lab{i}', {{ opacity: 0, y: 14 }}, {{ opacity: 1, y: 0, duration: 0.35, ease: 'power3.out' }}, {t - 0.1:.2f});
  tl.set('#s02-ph', {{ display: 'none' }}, {t:.2f});
  tl.set('#s02-caret', {{ display: 'none' }}, {t:.2f});
  tl.set('#s02-q{i}', {{ display: 'inline' }}, {t:.2f});
  tl.set('#s02-caret2', {{ opacity: 1 }}, {t:.2f});
  hfType(tl, document.getElementById('s02-q{i}'), {q!r}, {t:.2f}, {CPS});
  // select all, then delete
  tl.set('#s02-caret2', {{ opacity: 0 }}, {sel:.2f});
  tl.set('#s02-q{i}', {{ backgroundColor: 'rgba(217,119,87,0.4)' }}, {sel:.2f});
  tl.set('#s02-q{i}', {{ display: 'none' }}, {gone:.2f});
  tl.set('#s02-ph', {{ display: 'inline' }}, {gone:.2f});
  tl.set('#s02-caret', {{ display: 'block', opacity: 1 }}, {gone:.2f});
""")
        t = gone + 0.3
    js.append(f"  tl.to('#s02-lab{len(DELETED) - 1}', {{ opacity: 0, duration: 0.25 }}, {t + 0.05:.2f});\n")
    assert t < b - a, (t, b - a)
    ep.add("s02", a, b, css, body, "".join(js))


# =================================================================== s05 this time: typed and sent
def s05_send(ep, a, b, v, cs):
    fmt = ep.fmt
    g = geom(fmt, v)
    Z = g["Z"]
    inner = composer_piece("s05", g, 1)
    field = ((g["cx"] + 2 + 14 + 60) * Z, (g["cy"] + 2 + 14 + 16) * Z)
    rest = (field[0] + (380 if v else 760), field[1] + (330 if v else 300))
    send = ((g["cx"] + g["cw"] - 2 - 14 - 22) * Z, (g["cy"] + 2 + 14 + 20) * Z)
    t = 0.75
    end = t + len(PROMPT) / CPS
    css = f"""
#s05-cam {{ transform-origin: {fmt.cx if v else send[0]:.0f}px {send[1]:.0f}px; }}
"""
    body = f"""
    <div id="s05-cam" class="fill">
      {ui.appz('s05-z', fmt, Z, inner)}
      {cursor('s05-cur', cs)}
    </div>
"""
    js = f"""
  tl.fromTo('#s05-z', {{ opacity: 0, y: 24 }}, {{ opacity: 1, y: 0, duration: 0.4, ease: 'expo.out' }}, 0);
  tl.fromTo('#s05-cam', {{ scale: 1 }}, {{ scale: {1.03 if v else 1.08}, duration: {b - a:.2f}, ease: 'power1.in' }}, 0);
  tl.fromTo('#s05-cur', {{ x: {rest[0]:.0f}, y: {rest[1] + 120:.0f} }}, {{ x: {field[0]:.0f}, y: {field[1]:.0f}, duration: 0.45, ease: 'power2.inOut' }}, 0.05);
  hfShape(tl, '#s05-cur', 0.45, 'ibeam');
  hfClick(tl, '#s05-cur', 0.55, 'ibeam');
  tl.set('#s05-caret', {{ opacity: 1 }}, 0);
  tl.set('#s05-ph', {{ display: 'none' }}, {t});
  tl.set('#s05-caret', {{ display: 'none' }}, {t});
  tl.set('#s05-q0', {{ display: 'inline' }}, {t});
  tl.set('#s05-caret2', {{ opacity: 1 }}, {t});
  hfShape(tl, '#s05-cur', {t + 0.05}, 'arrow');
  tl.to('#s05-cur', {{ x: {rest[0]:.0f}, y: {rest[1]:.0f}, duration: 0.5, ease: 'power2.out' }}, {t + 0.05});
  var end = hfType(tl, document.getElementById('s05-q0'), {PROMPT!r}, {t}, {CPS});
  tl.to('#s05-cur', {{ x: {send[0]:.0f}, y: {send[1]:.0f}, duration: 0.55, ease: 'power2.inOut' }}, end + 0.1);
  hfShape(tl, '#s05-cur', end + 0.6, 'hand');
  tl.to('#s05-send', {{ backgroundColor: '#C9684A', duration: 0.1 }}, end + 0.6);
  hfClick(tl, '#s05-cur', end + 0.8, 'hand');
  tl.to('#s05-send', {{ scale: 0.9, duration: 0.08 }}, end + 0.8);
  tl.to('#s05-send', {{ scale: 1, backgroundColor: '@ACC@', duration: 0.14 }}, end + 0.88);
  tl.set('#s05-q0', {{ display: 'none' }}, end + 0.95);
  tl.set('#s05-ph', {{ display: 'inline' }}, end + 0.95);
  tl.set('#s05-caret2', {{ opacity: 0 }}, end + 0.95);
  tl.set('#s05-caret', {{ display: 'block', opacity: 1 }}, end + 0.95);
"""
    assert end + 1.0 < b - a, (end, b - a)
    ep.add("s05", a, b, css, body, js)


# =================================================================== s06 the answer streams
def s06_answer(ep, a, b, v):
    fmt = ep.fmt
    Z = 2.2
    W, H = fmt.W / Z, fmt.H / Z
    if v:
        colw, pad = 420, 18
        col_top = fmt.cy / Z - 165
        win_h = 360
    else:
        colw, pad = 700, 56
        col_top = H / 2 - 128
        win_h = 285
    cx = (W - colw) / 2
    wtl, wend = ui.worked_js("s06", 0.5, len(STEPS))
    inner = f"""
        <div id="s06-win" class="a-win" style="left:{cx - pad:.2f}px;top:{col_top - 30:.2f}px;width:{colw + 2 * pad}px;height:{win_h}px"></div>
        <div id="s06-col" class="a-col" style="left:{cx:.2f}px;top:{col_top:.2f}px;width:{colw}px">
          {ui.user_message('s06-u', PROMPT, wrap=v)}
          {ui.worked('s06', 2, STEPS)}
          {ui.answer('s06-ai', ANSWER)}
        </div>
"""
    css = f"""
#s06-cam {{ transform-origin: {fmt.cx}px {fmt.cy:.0f}px; }}
"""
    body = f"""
    <div id="s06-cam" class="fill">{ui.appz('s06-z', fmt, Z, inner)}</div>
"""
    js = f"""
  tl.fromTo('#s06-z', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.25 }}, 0);
  tl.fromTo('#s06-u-bub', {{ opacity: 0, y: 50 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  {wtl}
  hfStream(tl, '#s06-ai p', {wend + 0.1:.2f}, 0.075);
  tl.fromTo('#s06-cam', {{ scale: 1 }}, {{ scale: 1.035, duration: {b - a:.2f}, ease: 'none' }}, 0);
"""
    nwords = sum(len(p.split()) for p in ANSWER)
    assert wend + 0.1 + nwords * 0.075 + 0.5 < b - a, (wend, nwords, b - a)
    ep.add("s06", a, b, css, body, js)


# =================================================================== s07 the stored chat row, sealed
def s07_row(ep, a, b, v, cs):
    fmt = ep.fmt
    uid = mask_uuid(C["user_id"])
    rows_src = [C["others"][0], {"id": C["row_id"], "payload": C["envelope_text"], "updated_at": C["updated_at"]},
                C["others"][1], C["others"][2]]
    mine = 1
    if v:
        cols = [("id", "uuid", 290), ("encrypted_payload", "text", 660)]
        rows = [[esc(r["id"]), esc(r["payload"])] for r in rows_src]
        left = 32
        top = round(fmt.cy - (92 + 72 + 4 * 80) / 2) - 60
        ex = dict(left=40, top=330, width=1000)
        lines, lsize, ltop = ["Our server stores", "only ciphertext."], 92, 1270
    else:
        cols = [("id", "uuid", 300), ("user_id", "uuid", 340), ("encrypted_payload", "text", 640), ("updated_at", "timestamptz", 376)]
        rows = [[esc(r["id"]), uid, esc(r["payload"]), r["updated_at"]] for r in rows_src]
        left, top = 100, 200
        ex = dict(left=160, top=110, width=1600)
        lines, lsize, ltop = ["Our server stores only ciphertext."], 88, 830
    pay_col = len(cols) - 2 if not v else 1
    cell_x = left + 64 + sum(c[2] for c in cols[:pay_col])
    cell_y = top + 92 + 72 + mine * 80
    table = ui.db_table("s07-t", "encrypted_chats", "public", cols, rows, mine=mine, left=left, top=top)
    viewer = ui.envelope_viewer("s07-ex", "encrypted_payload", "text", f"row {C['row_id'][:8]}…", ENV,
                                ex["left"], ex["top"], ex["width"], icon="key")
    lh = round(lsize * 1.12)
    ldivs = "".join(f'<div class="card-line serif" id="s07-l{i}" style="top:{ltop + i * lh}px;font-size:{lsize}px;line-height:{lh}px">{esc(t)}</div>'
                    for i, t in enumerate(lines))
    css = f"""
#s07-ex {{ opacity: 0; }}
#s07-sel {{ left: {cell_x}px; top: {cell_y}px; width: {cols[pay_col][2]}px; height: 80px; }}
"""
    body = f"""
    <div id="s07-tw" class="fill">{table}<div class="sb-sel" id="s07-sel"></div></div>
    {viewer}
    {ldivs}
    {cursor('s07-cur', cs)}
"""
    js = f"""
  tl.fromTo('#s07-t', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  tl.fromTo('#s07-t .sb-tr', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.25, stagger: 0.05 }}, 0.1);
  tl.fromTo('#s07-cur', {{ x: {fmt.W - 160}, y: {fmt.H + 60} }}, {{ x: {cell_x + cols[pay_col][2] * 0.5:.0f}, y: {cell_y + 40}, duration: 0.8, ease: 'power2.inOut' }}, 0.3);
  tl.to('#s07-t-r{mine}', {{ backgroundColor: '#F1F3F5', duration: 0.15 }}, 0.95);
  hfClick(tl, '#s07-cur', 1.15);
  tl.to('#s07-sel', {{ opacity: 1, duration: 0.08 }}, 1.2);
  hfClick(tl, '#s07-cur', 1.42);
  tl.to('#s07-cur', {{ x: {fmt.W - 120}, y: {fmt.H + 80}, duration: 0.55, ease: 'power3.in' }}, 1.6);
  tl.to('#s07-tw', {{ opacity: 0, y: -40, duration: 0.3, ease: 'power2.in' }}, 1.6);
  tl.fromTo('#s07-ex', {{ opacity: 0, scale: 0.94, y: 60 }}, {{ opacity: 1, scale: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 1.7);
  tl.fromTo('#s07-ex-b .ex-l', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.2, stagger: 0.07 }}, 1.85);
  tl.fromTo('#s07-ex', {{ y: 0 }}, {{ y: -12, duration: {b - a - 2.2:.2f}, ease: 'none', immediateRender: false }}, 2.2);
  {''.join(f"hfReveal(tl, '#s07-l{i}', {2.5 + i * 0.4:.2f}, 0.08);" for i in range(len(lines)))}
"""
    ep.add("s07", a, b, css, body, js)


# =================================================================== s08 brown block: the question becomes ciphertext
def s08_block(ep, a, b, v):
    fmt = ep.fmt
    shown = CT[:len(PROMPT)]
    if v:
        bub_top, bfs, lock_top = 520, 34, 380
        lines, lsize, ltop = ["Encrypted on", "your device.", "The key never", "leaves it."], 100, 760
    else:
        bub_top, bfs, lock_top = 330, 44, 180
        lines, lsize, ltop = ["Encrypted on your device.", "The key never leaves it."], 96, 560
    lh = round(lsize * 1.14)
    ldivs = "".join(f'<div class="card-line serif" id="s08-l{i}" style="top:{ltop + i * lh}px;font-size:{lsize}px;line-height:{lh}px;color:@CANVAS@">{esc(t)}</div>'
                    for i, t in enumerate(lines))
    css = f"""
#s08-bg {{ background: @BROWN@; }}
#s08-all {{ transform-origin: {fmt.cx}px {bub_top + 60}px; }}
#s08-bw {{ position: absolute; left: 0; right: 0; top: {bub_top}px; display: flex; justify-content: center; }}
#s08-bub {{ font-size: {bfs}px; padding: 26px 36px; border-radius: 42px; border-width: 2px; max-width: none; }}
#s08-lock {{ position: absolute; left: {fmt.cx - 48}px; top: {lock_top}px; width: 96px; height: 96px; border-radius: 50%; background: @CANVAS@; color: @BROWN@; display: flex; align-items: center; justify-content: center; }}
"""
    body = f"""
    <div id="s08-bg" class="fill"></div>
    <div id="s08-all" class="fill a-vars">
      <div id="s08-bw"><p id="s08-bub" class="a-bubble"><span id="s08-txt">{esc(PROMPT)}</span></p></div>
      <div id="s08-lock">{hi('h-lock', 56)}</div>
      {ldivs}
    </div>
"""
    js = f"""
  var plain = {PROMPT!r}, cipher = {shown!r};
  var pool = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  var el = document.getElementById('s08-txt');
  el.textContent = '';
  var spans = Array.from(plain).map(function (c) {{ var s = document.createElement('span'); s.textContent = c; el.appendChild(s); return s; }});
  function render(t) {{
    spans.forEach(function (s, i) {{
      var ti = i * 0.025;
      var c;
      if (t <= 0 || t < ti) c = plain[i];
      else if (t < ti + 0.22) c = pool[Math.floor(hfHash(i, Math.floor(t * 30)) * pool.length)];
      else c = cipher[i];
      if (s.textContent !== c) s.textContent = c;
    }});
  }}
  var prox = {{ t: 0 }};
  render(0);
  tl.fromTo('#s08-all', {{ scale: 1.0 }}, {{ scale: 1.04, duration: {b - a:.2f}, ease: 'none' }}, 0);
  tl.fromTo('#s08-bub', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.45, ease: 'expo.out' }}, 0);
  tl.fromTo(prox, {{ t: 0 }}, {{ t: 1.3, duration: 1.3, ease: 'none', onUpdate: function () {{ render(prox.t); }} }}, 0.35);
  tl.to('#s08-bub', {{ backgroundColor: '#46302A', borderColor: 'rgba(244,238,228,0.3)', duration: 0.9, ease: 'power1.inOut' }}, 0.6);
  tl.fromTo('#s08-lock', {{ opacity: 0, y: 30, scale: 0.7 }}, {{ opacity: 1, y: 0, scale: 1, duration: 0.45, ease: 'back.out(1.5)' }}, 1.4);
  {''.join(f"hfReveal(tl, '#s08-l{i}', {0.9 + i * (0.3 if v else 0.6):.2f});" for i in range(len(lines)))}
"""
    ep.add("s08", a, b, css, body, js)


if __name__ == "__main__":
    which = sys.argv[1:] or ["16x9", "9x16"]
    if "16x9" in which:
        build(LANDSCAPE, VIDEOS / "chuk-15-hold-the-key")
    if "9x16" in which:
        build(VERTICAL, VIDEOS / "chuk-15-hold-the-key-vertical")
