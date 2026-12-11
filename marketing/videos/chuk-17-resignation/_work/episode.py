#!/usr/bin/env python3
"""Episode 17 "resignation" ("Who holds the key?", wave 2): the spec and the scene code.

Story (SERIES-PRIVACY.md, Wave 2 row 17, shared s01-s07 pattern):
  s01 canvas hook: three crumpled drafts "Dear Mark,", each with a struck-out line.
  s02 card: the situation in one line.
  s03 the real composer: the prompt is typed and sent.  s03b the answer streams: the letter.
  s04 card: "So who has all this now?"
  s05 server view: the encrypted_chats row, then the opened envelope (real seal_chat ciphertext).
  s06 brown block: "Who holds the key?" "You." + the claim line.
  s07 end card.
Claim (PRIVACY_CLAIMS.md, Chats + Key, may say): chats are encrypted on your device before
we store them; your key never leaves your device. Never "nobody reads it", never "end-to-end"
(api.chuk.chat and the model get the prompt in plain text to answer).

Builds both formats from one spec:
  ../chuk-17-resignation/            16:9 1920x1080 (X post)
  ../chuk-17-resignation-vertical/   9:16 1080x1920 (Reel, re-laid out, not cropped)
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
from chukvid.core import cursor, esc  # noqa: E402
import pieces  # noqa: E402
from story import ANSWER, PROMPT  # noqa: E402

MUSIC = VIDEOS.parent / "_shared/music/s2-sky-falling-45s.wav"
DUR = 45.0
C = json.loads((HERE / "cipher.json").read_text())
ENV = C["envelope"]
STEPS = [("h-bulb", "User asks for a short, kind resignation letter.", None)]

# ------------------------------------------------------------------ cuts on the beat grid
# s2-sky-falling-45s: 122.6 BPM, beat 0.49 s (same edit as episode 10). Quiet dip 18-19.8
# under the answer, the drop at 27.48 (the envelope opens on it), full energy to 42, fade
# under the end card. Rough targets, snapped to beats with strength >= 0.4.
TARGETS = [4.18, 7.12, 13.98, 21.36, 24.75, 31.41, 38.24]


def build(fmt, folder):
    ep = Episode(folder, fmt, DUR, MUSIC, extra_css=ui.ALL_CSS + pieces.PIECES_CSS)
    ep.write()                                   # scaffold first: `beats` needs the music in place
    grid = beats.ensure(folder)
    cut = beats.cuts(TARGETS, grid, DUR, strong=0.4)
    v = fmt.vertical
    cs = 1.3 if v else 1.0                       # cursor scale

    s01_drafts(ep, cut[0], cut[1], v)
    scenes.card(ep, "s02", cut[1], cut[2],
                ["You're quitting.", "The letter", "won't come."] if v
                else ["You're quitting.", "The letter won't come."])
    s03_type(ep, cut[2], cut[3], v, cs)
    s03b_answer(ep, cut[3], cut[4], v)
    scenes.card(ep, "s04", cut[4], cut[5], ["So who has", "all this now?"] if v else ["So who has all this now?"])
    s05_row(ep, cut[5], cut[6], v, cs)
    s06_block(ep, cut[6], cut[7], v)
    scenes.end_card(ep, "s07", cut[7], DUR)
    ep.write()
    ep.report()
    return ep


def serif_lines(cid, lines, top, size, color="@INK@", lh_f=1.1):
    lh = round(size * lh_f)
    return "".join(f'<div class="card-line serif" id="{cid}-l{i}" style="top:{top + i * lh}px;font-size:{size}px;'
                   f'line-height:{lh}px;color:{color}">{esc(t)}</div>' for i, t in enumerate(lines))


# =================================================================== s01 three crumpled drafts (hook)
DRAFTS = [
    [("I quit.", True)],
    [("I'm so sorry, but", True), ("I can't stay", True)],
    [("After a lot of thought,", False), ("I have decided to", True)],
]


def s01_drafts(ep, a, b, v):
    fmt = ep.fmt
    if v:
        boxes = [(70, 250, 700, 560, -5), (330, 600, 700, 560, 4), (110, 950, 700, 560, -2.5)]
        pad, hs, ls = 62, 84, 54
    else:
        boxes = [(130, 215, 540, 640, -6), (690, 185, 540, 640, 3), (1250, 235, 540, 640, -4)]
        pad, hs, ls = 56, 74, 43
    sheets = "".join(pieces.draft(f"s01-d{i}", i, x, y, w, h, r, DRAFTS[i], pad, hs, ls)
                     for i, (x, y, w, h, r) in enumerate(boxes))
    css = f"""
#s01-all {{ transform-origin: {fmt.cx}px {fmt.cy}px; }}
"""
    body = f"""
    <div id="s01-all" class="fill">{sheets}</div>
"""
    js = [f"tl.fromTo('#s01-all', {{ scale: 1 }}, {{ scale: 1.035, duration: {b - a:.2f}, ease: 'none' }}, 0);",
          "tl.set('.dr-x', { scaleX: 0, rotation: -1.2 }, 0);"]
    for i, (_, _, _, _, r) in enumerate(boxes):
        t = 0.15 + i * 0.62
        o0 = 1 if i == 0 else 0                  # frame 0 is the thumbnail: the first sheet is already there
        js.append(f"tl.fromTo('#s01-d{i}', {{ opacity: {o0}, y: {30 if i == 0 else 70}, rotation: {r * (1.4 if i == 0 else 2.2):.1f}, scale: {0.97 if i == 0 else 0.9} }}, "
                  f"{{ opacity: 1, y: 0, rotation: {r}, scale: 1, duration: 0.55, ease: 'expo.out' }}, {0 if i == 0 else t:.2f});")
        st = t + 0.5
        for k, (_, struck) in enumerate(DRAFTS[i]):
            if struck:
                js.append(f"tl.to('#s01-d{i}-x{k}', {{ scaleX: 1, duration: 0.28, ease: 'power2.inOut' }}, {st:.2f});")
                st += 0.3
    ep.add("s01", a, b, css, body, "\n  ".join(js))


# =================================================================== s03 the prompt is typed and sent
def s03_type(ep, a, b, v, cs):
    fmt = ep.fmt
    if v:
        Z, win, cw = 1.9, dict(left=24, top=300, w=520, h=420), 460
    else:
        Z, win, cw = 2.2, dict(left=60, top=40, w=753, h=410), 660
    H = fmt.H / Z
    cl = win["left"] + (win["w"] - cw) / 2
    comp_bottom_y = win["top"] + win["h"] - 44
    bottom = H - comp_bottom_y
    comp_top = comp_bottom_y - 135
    # the field has maxLines: null (chat_ui_desktop.dart): in the narrow 9:16 window the
    # prompt wraps to two lines and the composer grows upwards (field 4 + 2 x 23.8 px
    # instead of min 40); in 16:9 it stays on one line
    grown = comp_top - ((4 + 2 * 17 * 1.4 - 40) if v else 0)
    field = ((cl + 2 + 14 + 6) * Z, (comp_top + 14 + 14) * Z)
    send = ((cl + cw - 2 - 14 - 22) * Z, (grown + 2 + 14 + 18) * Z)
    inner = f"""
        <div id="s03-win" class="a-win" style="left:{win['left']}px;top:{win['top']}px;width:{win['w']}px;height:{win['h']}px"></div>
        {ui.composer('s03', cw, cl, bottom=bottom)}
        {ui.disclaimer('s03-disc', comp_bottom_y + 8)}
"""
    cam_o = ((win["left"] + win["w"] / 2) * Z, (comp_top + 60) * Z)
    css = f"""
#s03-cam {{ transform-origin: {cam_o[0]:.0f}px {cam_o[1]:.0f}px; }}
#s03-disc {{ left: {win['left']}px; width: {win['w']}px; right: auto; }}
#s03-comp .a-field {{ white-space: normal; }}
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
  tl.fromTo('#s03-cur', {{ x: {field[0] + 300:.0f}, y: {fmt.H + 60} }}, {{ x: {field[0]:.0f}, y: {field[1]:.0f}, duration: 0.8, ease: 'power2.inOut' }}, 0.2);
  hfShape(tl, '#s03-cur', 0.75, 'ibeam');
  hfClick(tl, '#s03-cur', 1.05, 'ibeam');
  tl.set('#s03-caret', {{ opacity: 1 }}, 1.1);
  tl.set('#s03-ph', {{ display: 'none' }}, {type_start});
  tl.set('#s03-caret', {{ display: 'none' }}, {type_start});
  tl.set('#s03-typed', {{ display: 'inline' }}, {type_start});
  tl.set('#s03-caret2', {{ opacity: 1 }}, {type_start});
  hfShape(tl, '#s03-cur', {type_start + 0.05}, 'arrow');
  tl.to('#s03-cur', {{ x: {field[0] + (60 if v else 120):.0f}, y: {field[1] - (380 if v else 200):.0f}, duration: 0.6, ease: 'power2.out' }}, {type_start + 0.05});
  var end = hfType(tl, document.getElementById('s03-typed'), {PROMPT!r}, {type_start}, 18);
  tl.to('#s03-cur', {{ x: {send[0]:.0f}, y: {send[1]:.0f}, duration: 0.7, ease: 'power2.inOut' }}, end + 0.12);
  hfShape(tl, '#s03-cur', end + 0.75, 'hand');
  tl.to('#s03-send', {{ backgroundColor: '#C9684A', duration: 0.1 }}, end + 0.75);
  hfClick(tl, '#s03-cur', end + 0.95, 'hand');
  tl.to('#s03-send', {{ scale: 0.9, duration: 0.08 }}, end + 0.95);
  tl.to('#s03-send', {{ scale: 1, backgroundColor: '@ACC@', duration: 0.14 }}, end + 1.03);
  tl.set('#s03-typed', {{ display: 'none' }}, end + 1.1);
  tl.set('#s03-ph', {{ display: 'inline' }}, end + 1.1);
  tl.set('#s03-caret2', {{ opacity: 0 }}, end + 1.1);
  tl.set('#s03-caret', {{ display: 'block', opacity: 1 }}, end + 1.1);
  tl.fromTo('#s03-cam', {{ scale: 1 }}, {{ scale: 1.05, duration: {b - a - 0.6:.2f}, ease: 'power1.inOut' }}, 0.6);
"""
    assert type_end + 1.2 < b - a, (type_end, b - a)
    ep.add("s03", a, b, css, body, js)


# =================================================================== s03b the answer streams: the letter
def s03b_answer(ep, a, b, v):
    fmt = ep.fmt
    if v:
        Z, colw, col_top = 2.2, 440, 118
    else:
        Z, colw, col_top = 2.0, 728, 50
    W, H = fmt.W / Z, fmt.H / Z
    cx = (W - colw) / 2
    win_top = col_top - 30
    win_h = (fmt.H - 300) / Z - win_top if v else H - win_top + 40
    wtl, wend = ui.worked_js("s3b", 0.95, len(STEPS))
    inner = f"""
        <div id="s3b-win" class="a-win" style="left:{cx - (16 if v else 56):.2f}px;top:{win_top}px;width:{colw + (32 if v else 112)}px;height:{win_h:.0f}px"></div>
        <div id="s3b-col" class="a-col" style="left:{cx:.2f}px;top:{col_top}px;width:{colw}px">
          {ui.user_message('s3b-u', PROMPT, wrap=True)}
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
    # push-in on the letter body
    ox, oy = (cx + colw * 0.35) * Z, fmt.cy + (120 if v else 160)
    css = f"""
#s3b-cam {{ transform-origin: {ox:.0f}px {oy:.0f}px; }}
"""
    body = f"""
    <div id="s3b-cam" class="fill" data-layout-allow-overflow>{ui.appz('s3b-z', fmt, Z, inner)}</div>
"""
    js = f"""
  tl.fromTo('#s3b-z', {{ opacity: 0 }}, {{ opacity: 1, duration: 0.3 }}, 0);
  tl.fromTo('#s3b-u-bub', {{ opacity: 0, y: 50 }}, {{ opacity: 1, y: 0, duration: 0.5, ease: 'expo.out' }}, 0.05);
  {wtl}
  {chr(10).join('  ' + s for s in streams)}
  tl.fromTo('#s3b-cam', {{ scale: 1 }}, {{ scale: {1.03 if v else 1.06}, duration: {b - a - 1.0:.2f}, ease: 'power1.inOut' }}, 1.0);
"""
    ep.add("s03b", a, b, css, body, js)


# =================================================================== s05 the stored row, then the opened envelope
def big_table_css(cid):
    """08's table editor, type raised to 30 px (16:9 floor for table text), as in episode 12."""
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


def s05_row(ep, a, b, v, cs):
    fmt = ep.fmt
    uid = mask_uuid_short(C["user_id"])
    rows_src = [(C["row_id"], C["envelope_text"], C["updated_at"])] + [
        (o["id"], o["payload"], o["updated_at"]) for o in C["others"]]
    t_open = 2.65                                 # lands on the drop (27.48 s)
    if v:
        cid = "s05-rp"
        pay = C["envelope_text"]
        card = pieces.record_panel(cid, "encrypted_chats", "row " + mask_uuid_short(C["row_id"]), [
            ("id", "uuid", esc(mask_uuid_short(C["row_id"]))),
            ("user_id", "uuid", esc(uid)),
            ("encrypted_payload", "text", esc(pay[:44 * 4 - 1]) + "…"),
            ("updated_at", "timestamptz", esc(C["updated_at"]))], 40, 250, 1000, ui.SVG["table"])
        # the payload field: bar 92 + two fields (22 + 44 + 10 + 74) + label of the third
        target = (40 + 420, 250 + 92 + 2 * 150 + 22 + 44 + 10 + 100)
        ex = dict(left=40, top=250, width=1000)
        lines, ltop, lsize = ["Your letter,", "as we store it."], 1250, 100
        sel = ""
        tcss = f"#{cid} .sb-name {{ font-size: 40px; }} #{cid} .sb-tag {{ font-size: 34px; }} #{cid} .sb-bar {{ height: 92px; }}"
        rowsel = f"#{cid}-v2"
    else:
        cid = "s05-tb"
        cols = [("id", "uuid", 270), ("user_id", "uuid", 270), ("encrypted_payload", "text", 700),
                ("updated_at", "timestamptz", 480)]
        rows = [[esc(mask_uuid_short(r)), esc(uid), esc(p[:60]), esc(ts)] for r, p, ts in rows_src]
        left, top = 67, 250
        card = ui.db_table(cid, "encrypted_chats", "public", cols, rows, mine=0, left=left, top=top)
        cx = left + 64 + 270 + 270
        sel = f'<div class="sb-sel" id="s05-sel" style="left:{cx}px;top:{top + 92 + 72}px;width:702px;height:80px"></div>'
        target = (cx + 330, top + 92 + 72 + 46)
        ex = dict(left=160, top=110, width=1600)
        lines, ltop, lsize = ["Your letter, as we store it."], 800, 96
        tcss = big_table_css(cid)
        rowsel = f"#{cid}-r0"
    # the whole envelope, ciphertext uncut: this is everything the row holds
    viewer = ui.envelope_viewer("s05-ex", "encrypted_payload", "text", "" if v else "row " + mask_uuid_short(C["row_id"]),
                                ENV, ex["left"], ex["top"], ex["width"], icon="key")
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
  tl.fromTo('#s05-cur', {{ x: {fmt.W - 200}, y: {fmt.H + 60} }}, {{ x: {target[0]:.0f}, y: {target[1]:.0f}, duration: 0.9, ease: 'power2.inOut' }}, 0.7);
  tl.to('{rowsel}', {{ backgroundColor: {'"#EEF0F3"' if v else '"#F1F3F5"'}, duration: 0.15 }}, 1.6);
  hfClick(tl, '#s05-cur', 1.95);
  {"" if v else "tl.to('#s05-sel', { opacity: 1, duration: 0.08 }, 2.0);"}
  hfClick(tl, '#s05-cur', 2.25);
  tl.to('#s05-cur', {{ x: {fmt.W - 120}, y: {fmt.H + 80}, duration: 0.55, ease: 'power3.in' }}, {t_open - 0.2:.2f});
  tl.to('#s05-tw', {{ opacity: 0, y: -40, duration: 0.3, ease: 'power2.in' }}, {t_open - 0.25:.2f});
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
        claim, ctop, csize = ["Encrypted on your device", "before we store it.", "Your key never leaves",
                              "your device."], 1070, 64
    else:
        q, qtop, qsize = ["Who holds the key?"], 190, 100
        you_top, you_size = 335, 230
        claim, ctop, csize = ["Encrypted on your device before we store it.",
                              "Your key never leaves your device."], 670, 60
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
        build(LANDSCAPE, VIDEOS / "chuk-17-resignation")
    if "9x16" in which:
        build(VERTICAL, VIDEOS / "chuk-17-resignation-vertical")
