#!/usr/bin/env python3
"""Episode 19 "wedding-speech": the spec and the episode-only scene code.

Series "Who holds the key?" (SERIES-PRIVACY.md, Wave 2, row 19). Pattern s01-s07:
s01 the mess (index cards of a best-man speech, crossed out, a sticky note "too long"),
s02 card, s03 the real app (prompt typed and sent, the speech streams), s04 card
"So who has all this now?", s05 the stored row in encrypted_chats, then the opened
envelope (real sealChatPayload ciphertext), s06 brown block "Who holds the key?" / "You."
+ the claim line, s07 end card.
Claim (PRIVACY_CLAIMS.md, Chats + Key, may say): chats are encrypted on your device before
we store them; your key never leaves your device. Not said: "nobody can read it",
"end-to-end" (the model gets the prompt in plain text to answer).

Builds both formats from one spec:
  ../chuk-19-wedding-speech/            16:9 1920x1080
  ../chuk-19-wedding-speech-vertical/   9:16 1080x1920 (re-laid out, not cropped)
Run (once): python3 _work/make_assets.py   then: python3 _work/episode.py
"""
import json
import math
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
PROJ = HERE.parent
VIDEOS = PROJ.parent
sys.path.insert(0, str(VIDEOS / "_lib"))
sys.path.insert(0, str(HERE))

from chukvid import LANDSCAPE, VERTICAL, Episode, beats, scenes, ui  # noqa: E402
from chukvid.cipher import mask_uuid_short  # noqa: E402
from chukvid.core import cursor, esc  # noqa: E402
import pieces  # noqa: E402
from story import ANSWER, PROMPT  # noqa: E402

MUSIC = VIDEOS.parent / "_shared/music/s3-english-garden-45s.wav"
DUR = 45.0
C = json.loads((HERE / "cipher.json").read_text())
ENV = C["envelope"]
CT = ENV["ciphertext"]
STEPS = [("h-bulb", "User wants a short best-man speech with one camping story.", None)]
CPS = 18                                     # typing, chars/s
WORD = 0.065                                 # answer stream, s per word

# ------------------------------------------------------------------ cuts on the beat grid
# s3-english-garden: 117 BPM, beat 0.51 s. Rough targets, snapped to the beat grid. The
# brown block runs to 36.35 so the claim can be read; the end card holds the rest.
TARGETS = [4.1, 7.2, 21.5, 24.0, 29.7, 36.35]


def build(fmt, folder):
    ep = Episode(folder, fmt, DUR, MUSIC, extra_css=ui.ALL_CSS + pieces.CSS + EP_CSS)
    ep.write()                                   # scaffold first: `beats` needs the music in place
    grid = beats.ensure(folder)
    cut = beats.cuts(TARGETS, grid, DUR, strong=0.4)
    v = fmt.vertical
    cs = 1.3 if v else 1.0                       # cursor scale

    s01_hook(ep, cut[0], cut[1], v)
    scenes.card(ep, "s02", cut[1], cut[2],
                ["Best man", "on Saturday.", "The speech is", "still a secret."] if v
                else ["Best man on Saturday.", "The speech is still a secret."])
    s03_chat(ep, cut[2], cut[3], v, cs)
    scenes.card(ep, "s04", cut[3], cut[4], ["So who has", "all this now?"] if v else ["So who has all this now?"])
    s05_row(ep, cut[4], cut[5], v, cs)
    s06_key(ep, cut[5], cut[6], v)
    scenes.end_card(ep, "s07", cut[6], DUR)
    ep.write()
    ep.report()
    return ep


EP_CSS = """
.nul { color: #889096; }
"""


# =================================================================== s01 the mess: index cards
def s01_hook(ep, a, b, v):
    fmt = ep.fmt
    c1 = ["Speech, draft 4", "Hi, for those who don't know me...", "I'm the best man.", "We met at school, in 2006..."]
    c2 = ["The camping trip!!", "tent, no poles", "slept in the car", "the bear?? (no)"]
    c3 = ["Thank you all", "thank the parents", "thank the band", "the toast"]
    if v:
        w, h, fs = 640, 384, 34
        cards = [("s01-c1", 70, 270, -5, c1, (1, 3)), ("s01-c3", 380, 610, 4, c3, ()),
                 ("s01-c2", 120, 860, -2, c2, (3,))]
        st = dict(x=700, y=980, size=250, rot=7, fs=52)
        lines, size, ltop = ["Draft four.", "Still too long."], 104, 1300
    else:
        w, h, fs = 560, 336, 30
        cards = [("s01-c1", 200, 150, -6, c1, (1, 3)), ("s01-c3", 1180, 130, 3, c3, ()),
                 ("s01-c2", 640, 330, -1.5, c2, (3,))]
        st = dict(x=1420, y=470, size=240, rot=7, fs=50)
        lines, size, ltop = ["Draft four. Still too long."], 92, 820
    html = "".join(pieces.index_card(cid, x, y, w, h, r, ls, fs, struck) for cid, x, y, r, ls, struck in cards)
    html += pieces.sticky("s01-st", st["x"], st["y"], st["size"], st["rot"], "too long", "6 min 40", st["fs"])
    lh = round(size * 1.12)
    ldivs = "".join(f'<div class="card-line serif" id="s01-l{i}" style="top:{ltop + i * lh}px;font-size:{size}px;'
                    f'line-height:{lh}px">{esc(t)}</div>' for i, t in enumerate(lines))
    css = f"""
#s01-all {{ transform-origin: {fmt.cx}px {fmt.cy}px; }}
.ix-x {{ transform: scaleX(0); }}
"""
    body = f"""
    <div id="s01-all" class="fill">
      <div class="fill" data-layout-allow-overlap>{html}</div>
      {ldivs}
    </div>
"""
    # pre-struck lines show at once; the last strike is drawn on screen
    js = f"""
  tl.fromTo('#s01-c1', {{ opacity: 1, y: 14 }}, {{ opacity: 1, y: 0, duration: 0.55, ease: 'expo.out' }}, 0.0);
  tl.fromTo('#s01-c3', {{ opacity: 0, y: 60 }}, {{ opacity: 1, y: 0, duration: 0.55, ease: 'expo.out' }}, 0.18);
  tl.fromTo('#s01-c2', {{ opacity: 0, y: 60 }}, {{ opacity: 1, y: 0, duration: 0.55, ease: 'expo.out' }}, 0.36);
  tl.set('#s01-c1-x1', {{ scaleX: 1 }}, 0);
  tl.to('#s01-c1-x3', {{ scaleX: 1, duration: 0.35, ease: 'power2.inOut' }}, 0.95);
  tl.to('#s01-c2-x3', {{ scaleX: 1, duration: 0.3, ease: 'power2.inOut' }}, 1.3);
  tl.fromTo('#s01-st', {{ opacity: 0, scale: 1.25, rotation: {st['rot'] + 8} }}, {{ opacity: 1, scale: 1, rotation: {st['rot']}, duration: 0.35, ease: 'power3.out' }}, 1.6);
  tl.fromTo('#s01-st-u', {{ scaleX: 0, transformOrigin: '0% 50%' }}, {{ scaleX: 1, duration: 0.3, ease: 'power2.out' }}, 1.95);
  {''.join(f"hfReveal(tl, '#s01-l{i}', {2.1 + i * 0.4:.2f});" for i in range(len(lines)))}
  tl.fromTo('#s01-all', {{ scale: 1 }}, {{ scale: 1.035, duration: {b - a:.2f}, ease: 'none' }}, 0);
"""
    ep.add("s01", a, b, css, body, js)


# =================================================================== s03 the real app: ask, the speech streams
def mono_lines(text, width):
    """Line count of mono 16.4 px text (JetBrains Mono advance 0.6 em) word-wrapped at width."""
    per = int(width // (16.4 * 0.6))
    n, cur = 1, 0
    for w in text.split(" "):
        add = len(w) if cur == 0 else len(w) + 1
        if cur + add > per:
            n, cur = n + 1, len(w)
        else:
            cur += add
    return n


def s03_chat(ep, a, b, v, cs):
    fmt = ep.fmt
    if v:
        Z = 2.2
        win = dict(left=15, top=100, w=461, h=600)        # app px; video y 220-1540
        cw = 425
    else:
        Z = 2.0
        win = dict(left=130, top=20, w=700, h=500)
        cw = 620
    W, H = fmt.W / Z, fmt.H / Z
    cl = win["left"] + (win["w"] - cw) / 2
    comp_bottom_y = win["top"] + win["h"] - 34
    bottom = H - comp_bottom_y
    comp_top = comp_bottom_y - 135                       # one line, empty
    area_top = win["top"] + 18
    area_h = comp_top - 12 - area_top
    colw = cw
    # content height estimate (app px) for the auto-scroll, checked on snapshots
    bub_w = colw * 0.8 - 30
    y = mono_lines(PROMPT, bub_w) * 22.6 + 22             # bubble
    bub_h = y
    y += 14 + 26 + 4 + 34                                 # worked block
    y += 8
    para_end = []
    for p in ANSWER:
        y += mono_lines(p, colw) * 16.4 * 1.45 + 8
        para_end.append(y)
    # composer field: text wraps like the real TextField (minLines 1, maxLines null)
    field_w = cw - 4 - 28 - 58
    n_wrap = max(1, math.ceil(len(PROMPT) * 8.7 / field_w))
    field = ((cl + 2 + 14 + 6) * Z, (comp_top + 14 + 14) * Z)
    send_cy_typed = comp_bottom_y - 135 - (n_wrap - 1) * 23.8 + 2 + 14 + 18
    send = ((cl + cw - 2 - 14 - 22) * Z, send_cy_typed * Z)
    inner = f"""
        <div id="s03-win" class="a-win" style="left:{win['left']}px;top:{win['top']}px;width:{win['w']}px;height:{win['h']}px"></div>
        <div id="s03-area" style="position:absolute;left:{cl:.2f}px;top:{area_top}px;width:{colw}px;height:{area_h:.2f}px;overflow:hidden">
          <div id="s03-col" class="a-col" style="left:0;top:0;width:{colw}px">
            {ui.user_message('s03-u', PROMPT, wrap=True)}
            {ui.worked('s03', 2, STEPS)}
            {ui.answer('s03-ai', ANSWER)}
          </div>
        </div>
        {ui.composer('s03', cw, cl, bottom=bottom)}
        {ui.disclaimer('s03-disc', comp_bottom_y + 8)}
"""
    css = f"""
#s03-cam {{ transform-origin: {fmt.cx}px {fmt.cy}px; }}
#s03-comp .a-field {{ white-space: normal; }}
#s03-u, #s03-tl, #s03-ai {{ opacity: 0; }}
"""
    body = f"""
    <div id="s03-cam" class="fill">
      {ui.appz('s03-z', fmt, Z, inner)}
      {cursor('s03-cur', cs)}
    </div>
"""
    t_click = 1.05
    t_type = 1.35
    t_end = t_type + len(PROMPT) / CPS
    t_send = t_end + 0.95
    t_msg = t_send + 0.15
    wtl, wend = ui.worked_js("s03", t_msg + 0.35, len(STEPS))
    # stream the paragraphs one after another; scroll so the newest line stays in view
    stream, scroll = [], []
    t = wend + 0.2
    for i, p in enumerate(ANSWER):
        nw = len(p.split())
        stream.append(f"hfStream(tl, '#s03-ai-p{i}', {t:.2f}, {WORD});")
        over = para_end[i] - area_h + 6
        if over > 0:                             # once it scrolls, the bubble leaves whole (no half-cut line at rest)
            over = max(over, bub_h + 8)
            scroll.append(f"tl.to('#s03-col', {{ y: {-over:.0f}, duration: {nw * WORD:.2f}, ease: 'none' }}, {t:.2f});")
        t += nw * WORD + 0.18
    t_done = t
    js = f"""
  tl.fromTo('#s03-z', {{ opacity: 0, y: 30 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  tl.set('#s03-caret', {{ opacity: 0 }}, 0);
  tl.fromTo('#s03-cur', {{ x: {fmt.W - 160}, y: {fmt.H + 60} }}, {{ x: {field[0]:.0f}, y: {field[1]:.0f}, duration: 0.75, ease: 'power2.inOut' }}, 0.2);
  hfShape(tl, '#s03-cur', 0.8, 'ibeam');
  hfClick(tl, '#s03-cur', {t_click}, 'ibeam');
  tl.set('#s03-caret', {{ opacity: 1 }}, {t_click + 0.05});
  tl.set('#s03-ph', {{ display: 'none' }}, {t_type});
  tl.set('#s03-caret', {{ display: 'none' }}, {t_type});
  tl.set('#s03-typed', {{ display: 'inline' }}, {t_type});
  tl.set('#s03-caret2', {{ opacity: 1 }}, {t_type});
  hfShape(tl, '#s03-cur', {t_type + 0.05}, 'arrow');
  tl.to('#s03-cur', {{ x: {field[0] + 240:.0f}, y: {field[1] - 260:.0f}, duration: 0.6, ease: 'power2.out' }}, {t_type + 0.05});
  var end = hfType(tl, document.getElementById('s03-typed'), {PROMPT!r}, {t_type}, {CPS});
  // send
  tl.to('#s03-cur', {{ x: {send[0]:.0f}, y: {send[1]:.0f}, duration: 0.6, ease: 'power2.inOut' }}, end + 0.12);
  hfShape(tl, '#s03-cur', end + 0.72, 'hand');
  tl.to('#s03-send', {{ backgroundColor: '#C9684A', duration: 0.1 }}, end + 0.72);
  hfClick(tl, '#s03-cur', {t_send:.2f}, 'hand');
  tl.to('#s03-send', {{ scale: 0.9, duration: 0.08 }}, {t_send:.2f});
  tl.to('#s03-send', {{ scale: 1, backgroundColor: '@ACC@', duration: 0.14 }}, {t_send + 0.08:.2f});
  tl.set('#s03-typed', {{ display: 'none' }}, {t_msg:.2f});
  tl.set('#s03-ph', {{ display: 'inline' }}, {t_msg:.2f});
  tl.set('#s03-caret2', {{ opacity: 0 }}, {t_msg:.2f});
  tl.set('#s03-caret', {{ display: 'block', opacity: 1 }}, {t_msg:.2f});
  tl.to('#s03-cur', {{ x: {fmt.W + 80}, y: {fmt.H - 200}, duration: 0.7, ease: 'power3.in' }}, {t_msg + 0.1:.2f});
  // the turn appears above the composer
  tl.fromTo('#s03-u', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.45, ease: 'expo.out' }}, {t_msg:.2f});
  tl.set('#s03-tl', {{ opacity: 1 }}, {t_msg + 0.3:.2f});
  tl.set('#s03-ai', {{ opacity: 1 }}, {t_msg + 0.3:.2f});
  {wtl}
  {' '.join(stream)}
  {' '.join(scroll)}
  tl.fromTo('#s03-cam', {{ scale: 1 }}, {{ scale: {1.04 if v else 1.05}, duration: {b - a:.2f}, ease: 'power1.inOut' }}, 0);
"""
    assert t_done + 0.5 < b - a, (t_done, b - a)
    print(f"  s03: area {area_h:.0f} app px, content {para_end[-1]:.0f}, answer done {a + t_done:.2f} (cut {b:.2f})")
    ep.add("s03", a, b, css, body, js)


# =================================================================== s05 the stored row, then the opened envelope
def big_table_css(cid):
    return f"""
#{cid} .sb-td, #{cid} .sb-th, #{cid} .sb-th span, #{cid} .sb-btn, #{cid} .sb-tag {{ font-size: 30px; }}
#{cid} .sb-th span {{ color: #889096; }}
#{cid} .sb-name {{ font-size: 36px; }}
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


def serif_lines(cid, lines, top, size, color="@INK@"):
    lh = round(size * 1.1)
    return "".join(f'<div class="card-line serif" id="{cid}-l{i}" style="top:{top + i * lh}px;font-size:{size}px;'
                   f'line-height:{lh}px;color:{color}">{esc(t)}</div>' for i, t in enumerate(lines))


def s05_row(ep, a, b, v, cs):
    fmt = ep.fmt
    rows_src = [(C["row_id"], C["envelope_text"], C["updated_at"])] + [
        (o["id"], o["payload"], o["updated_at"]) for o in C["others"]]
    uid = mask_uuid_short(C["user_id"])
    if v:
        cid = "s05-rp"
        pay = C["envelope_text"]
        card = pieces.record_panel(cid, "encrypted_chats", "row " + mask_uuid_short(C["row_id"]), [
            ("id", "uuid", esc(mask_uuid_short(C["row_id"]))),
            ("user_id", "uuid", esc(uid)),
            ("encrypted_payload", "text", esc(pay[:44 * 3 - 1]) + "…"),
            ("updated_at", "timestamptz", esc(C["updated_at"]))], 40, 250, 1000, ui.SVG["table"])
        target = (40 + 420, 250 + 92 + 150 * 2 + 22 + 44 + 10 + 80)
        ex = dict(left=40, top=300, width=1000, ct=45 * 6 - 22)
        lines, ltop, lsize = ["Stored as", "ciphertext."], 1230, 104
        sel = ""
        tcss = f"#{cid} .sb-name {{ font-size: 40px; }} #{cid} .sb-tag {{ font-size: 34px; }} #{cid} .sb-bar {{ height: 92px; }}"
        rowsel = f"#{cid}-v2"
    else:
        cid = "s05-tb"
        cols = [("id", "uuid", 300), ("user_id", "uuid", 300), ("encrypted_payload", "text", 680), ("updated_at", "timestamptz", 456)]
        rows = [[esc(mask_uuid_short(r)), esc(uid), esc(p[:40]), esc(ts)] for r, p, ts in rows_src]
        left, top = 89, 298
        card = ui.db_table(cid, "encrypted_chats", "public", cols, rows, mine=0, left=left, top=top)
        cx = left + 64 + 300 + 300
        sel = f'<div class="sb-sel" id="s05-sel" style="left:{cx}px;top:{top + 92 + 72}px;width:682px;height:80px"></div>'
        target = (cx + 330, top + 92 + 72 + 46)
        ex = dict(left=160, top=130, width=1600, ct=84 * 4 - 20)
        lines, ltop, lsize = ["Stored as ciphertext."], 830, 96
        tcss = big_table_css(cid)
        rowsel = f"#{cid}-r0"
    more = f"+ {len(CT) - ex['ct']:,} more characters"
    viewer = ui.envelope_viewer("s05-ex", "encrypted_payload", "text", "" if v else "row " + mask_uuid_short(C["row_id"]),
                                ENV, ex["left"], ex["top"], ex["width"], ct_chars=ex["ct"], more=more, icon="key")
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
    js = f"""
  tl.fromTo('#{cid}', {{ opacity: 0, y: 40 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0);
  tl.fromTo('#{cid} {".rp-f" if v else ".sb-tr"}', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.25, stagger: 0.07 }}, 0.1);
  tl.fromTo('#s05-cur', {{ x: {fmt.W - 200}, y: {fmt.H + 60} }}, {{ x: {target[0]:.0f}, y: {target[1]:.0f}, duration: 0.75, ease: 'power2.inOut' }}, 0.3);
  tl.to('{rowsel}', {{ backgroundColor: {'"#EEF0F3"' if v else '"#F1F3F5"'}, duration: 0.15 }}, 1.0);
  hfClick(tl, '#s05-cur', 1.1);
  {"" if v else "tl.to('#s05-sel', { opacity: 1, duration: 0.08 }, 1.15);"}
  hfClick(tl, '#s05-cur', 1.32);
  tl.to('#s05-cur', {{ x: {fmt.W - 120}, y: {fmt.H + 80}, duration: 0.55, ease: 'power3.in' }}, 1.5);
  tl.to('#s05-tw', {{ opacity: 0, y: -40, duration: 0.3, ease: 'power2.in' }}, 1.5);
  tl.fromTo('#s05-ex', {{ opacity: 0, scale: 0.94, y: 60 }}, {{ opacity: 1, scale: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 1.6);
  tl.fromTo('#s05-ex-b .ex-l', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.18, stagger: 0.07 }}, 1.72);
  tl.fromTo('#s05-ex', {{ y: 0 }}, {{ y: -12, duration: {b - a - 2.2:.2f}, ease: 'none', immediateRender: false }}, 2.2);
  {''.join(f"hfReveal(tl, '#s05-l{i}', {2.4 + i * 0.35:.2f}, 0.08);" for i in range(len(lines)))}
"""
    ep.add("s05", a, b, css, body, js)


# =================================================================== s06 brown block: who holds the key?
def s06_key(ep, a, b, v):
    fmt = ep.fmt
    if v:
        q, qs, qtop = ["Who holds", "the key?"], 120, 380
        you, ys, ytop = "You.", 240, 690
        claim, cls, ctop = ["Your chats are encrypted", "on your device before", "we store them.",
                            "Your key never leaves", "your device."], 60, 1020
    else:
        q, qs, qtop = ["Who holds the key?"], 112, 230
        you, ys, ytop = "You.", 220, 390
        claim, cls, ctop = ["Your chats are encrypted on your device before we store them.",
                            "Your key never leaves your device."], 54, 700
    def block(prefix, ls, size, top, color, extra=""):
        lh = round(size * 1.15)
        return "".join(f'<div class="card-line serif" id="{prefix}{i}" style="top:{top + i * lh}px;font-size:{size}px;'
                       f'line-height:{lh}px;color:{color}{extra}">{esc(t)}</div>' for i, t in enumerate(ls))
    css = f"""
#s06-bg {{ background: @BROWN@; }}
#s06-all {{ transform-origin: {fmt.cx}px {fmt.cy}px; }}
#s06-you {{ transform-origin: 50% 60%; }}
"""
    body = f"""
    <div id="s06-bg" class="fill"></div>
    <div id="s06-all" class="fill">
      {block('s06-q', q, qs, qtop, '@CANVAS@')}
      <div class="card-line serif" id="s06-you" style="top:{ytop}px;font-size:{ys}px;line-height:{round(ys * 1.1)}px;color:@CANVAS@">{you}</div>
      {block('s06-c', claim, cls, ctop, 'rgba(244,238,228,0.86)')}
    </div>
"""
    js = f"""
  tl.fromTo('#s06-all', {{ scale: 1.0 }}, {{ scale: 1.035, duration: {b - a:.2f}, ease: 'none' }}, 0);
  {''.join(f"hfReveal(tl, '#s06-q{i}', {0.15 + i * 0.3:.2f});" for i in range(len(q)))}
  tl.fromTo('#s06-you', {{ opacity: 0, scale: 0.86, y: 30 }}, {{ opacity: 1, scale: 1, y: 0, duration: 0.5, ease: 'back.out(1.4)' }}, 1.55);
  {''.join(f"hfReveal(tl, '#s06-c{i}', {2.55 + i * 0.3:.2f}, 0.05);" for i in range(len(claim)))}
"""
    ep.add("s06", a, b, css, body, js)


if __name__ == "__main__":
    which = sys.argv[1:] or ["16x9", "9x16"]
    if "16x9" in which:
        build(LANDSCAPE, VIDEOS / "chuk-19-wedding-speech")
    if "9x16" in which:
        build(VERTICAL, VIDEOS / "chuk-19-wedding-speech-vertical")
