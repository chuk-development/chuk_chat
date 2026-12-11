"""Episode-21-only pieces.

sheet_page()  a clearly fictional lab sheet (thyroid panel, TSH 4.9 flagged high) as a
              standalone HTML page. make_assets.py renders it twice: the flat paper alone
              (s01, the pen circles are drawn on top in the film) and as a phone photo on a
              desk with the circles inked in (the photo the user attaches). No real person,
              lab or data; generic, unbranded paper, not app UI.
pen_ellipse() a hand-drawn pen loop around a box (overshoots its start like a real pen).
pen_query()   a hand-drawn question mark (pen stroke + dot), not a font glyph.
"""
import math
import random

INK = "#22408C"            # blue ballpoint

PAPER_W, PAPER_H = 1210, 1660

PIECES_CSS = """
.lab { position: absolute; transform-origin: 50% 50%; filter: drop-shadow(0 22px 26px rgba(0,0,0,0.22)); }
.lab img { position: absolute; left: 0; top: 0; width: 100%; height: 100%; display: block; }
.lab svg { position: absolute; left: 0; top: 0; width: 100%; height: 100%; overflow: visible; }
.pen { fill: none; stroke: #22408C; stroke-linecap: round; stroke-linejoin: round; }
.pendot { fill: #22408C; }
.photo { position: absolute; border-radius: 14px; overflow: hidden; box-shadow: 0 24px 50px -22px rgba(0,0,0,0.45); }
.photo img { display: block; width: 100%; height: 100%; object-fit: cover; }
.pcap { position: absolute; text-align: center; font-family: 'Ubuntu', sans-serif; font-weight: 500; color: @SOFT@; white-space: nowrap; }
"""


def pen_ellipse(box, seed, pad=(26, 20), turns=1.12):
    """box: (x, y, w, h) in paper px. Returns an SVG path 'd' (polyline, 90 points)."""
    rnd = random.Random(seed)
    x, y, w, h = box
    cx, cy = x + w / 2, y + h / 2
    rx, ry = w / 2 + pad[0], h / 2 + pad[1]
    a0 = math.radians(rnd.uniform(200, 240))
    tilt = math.radians(rnd.uniform(-4, 4))
    wob = [rnd.uniform(0, math.tau) for _ in range(3)]
    pts = []
    n = 90
    for i in range(n + 1):
        u = i / n
        a = a0 + u * turns * math.tau
        r = 1 + 0.035 * math.sin(3 * a + wob[0]) + 0.02 * math.sin(5 * a + wob[1]) + 0.05 * u
        ex, ey = rx * r * math.cos(a), ry * r * math.sin(a)
        px = cx + ex * math.cos(tilt) - ey * math.sin(tilt)
        py = cy + ex * math.sin(tilt) + ey * math.cos(tilt)
        pts.append(f"{px:.1f},{py:.1f}")
    return "M" + " L".join(pts)


def pen_query(x, y, s=1.0):
    """A hand-drawn '?': hook stroke path 'd' and the dot (cx, cy, r), top-left at (x, y)."""
    def p(a, b):
        return f"{x + a * s:.1f},{y + b * s:.1f}"
    d = (f"M{p(2, 20)} C{p(0, 4)} {p(18, -2)} {p(30, 4)} C{p(44, 11)} {p(40, 30)} {p(28, 38)} "
         f"C{p(20, 44)} {p(18, 50)} {p(19, 62)}")
    return d, (x + 19.5 * s, y + 80 * s, 4.2 * s)


def circles_svg(geo, width=5.5):
    paths = "".join(f'<path class="pen" d="{d}" style="stroke-width:{width}px"/>' for d in geo["loops"])
    qd, (qx, qy, qr) = geo["query"]
    return (f'<svg viewBox="0 0 {PAPER_W} {PAPER_H}" width="{PAPER_W}" height="{PAPER_H}">{paths}'
            f'<path class="pen" d="{qd}" style="stroke-width:{width}px"/><circle class="pendot" cx="{qx}" cy="{qy}" r="{qr}"/></svg>')


_SHEET_CSS = """
  html, body { margin: 0; }
  .paper { position: absolute; width: 1210px; height: 1660px; background: #fbfaf6; box-sizing: border-box; padding: 90px 96px;
    font-family: 'DejaVu Sans', sans-serif; color: #23252b; }
  .hdr { display: flex; justify-content: space-between; align-items: flex-start; border-bottom: 4px solid #3b6b58; padding-bottom: 28px; }
  .labn { font-size: 46px; font-weight: bold; color: #3b6b58; letter-spacing: .5px; }
  .labn small { display: block; font-size: 24px; font-weight: normal; color: #5b6470; margin-top: 8px; letter-spacing: 0; }
  .logo { width: 92px; height: 92px; border-radius: 50%; border: 6px solid #3b6b58; position: relative; box-sizing: border-box; }
  .logo::before { content: ""; position: absolute; left: 20px; top: 37px; width: 40px; height: 6px; background: #3b6b58; }
  .logo::after { content: ""; position: absolute; left: 37px; top: 20px; width: 6px; height: 40px; background: #3b6b58; }
  h1 { font-size: 40px; margin: 44px 0 8px; letter-spacing: 1px; }
  .sub { font-size: 26px; color: #6b7280; margin-bottom: 34px; }
  .meta { display: grid; grid-template-columns: 1fr 1fr; gap: 14px 40px; font-size: 25px; padding: 24px 30px; background: #eff1ee; border-radius: 6px; }
  .meta b { color: #4b5563; font-weight: normal; display: inline-block; width: 200px; }
  table { width: 100%; border-collapse: collapse; margin-top: 50px; font-size: 38px; }
  th { text-align: left; font-size: 23px; color: #6b7280; text-transform: uppercase; letter-spacing: 1px; padding: 0 12px 16px; border-bottom: 2px solid #9aa3ad; }
  td { padding: 34px 12px; border-bottom: 1px solid #d5d9de; white-space: nowrap; }
  td.v { font-weight: bold; }
  td.h { color: #b4232a; font-weight: bold; }
  .flag { display: inline-block; width: 40px; text-align: center; font-size: 24px; line-height: 34px; border: 2px solid #b4232a; border-radius: 4px; color: #b4232a; margin-left: 14px; vertical-align: 4px; }
  .tgt { display: inline-block; }
  .note { margin-top: 46px; font-size: 25px; color: #4b5563; line-height: 1.5; }
  .sign { margin-top: 64px; display: flex; justify-content: space-between; font-size: 22px; color: #6b7280; }
  .sig { width: 380px; border-top: 2px solid #9aa3ad; padding-top: 10px; }
  .foot { position: absolute; left: 96px; right: 96px; bottom: 60px; font-size: 20px; color: #8a919a; border-top: 1px solid #d5d9de; padding-top: 18px; display: flex; justify-content: space-between; }
  .stamp { position: absolute; right: 120px; top: 262px; transform: rotate(-12deg); border: 5px solid rgba(180,35,42,.5); color: rgba(180,35,42,.55);
    font-size: 40px; font-weight: bold; letter-spacing: 6px; padding: 8px 26px; border-radius: 8px; }
  .pen { fill: none; stroke: #22408C; stroke-linecap: round; stroke-linejoin: round; }
  .pendot { fill: #22408C; }
  .ink { position: absolute; left: 0; top: 0; }
"""

_SHEET_BODY = """
<div class="paper" id="paper" style="{pos}">
  <div class="hdr">
    <div class="labn">Westbrook Example Laboratory<small>Fictional sample lab · 4 Demo Street · Sampletown</small></div>
    <div class="logo"></div>
  </div>
  <div class="stamp">SAMPLE</div>
  <h1>LABORATORY REPORT</h1>
  <div class="sub">Endocrinology · Thyroid panel</div>
  <div class="meta">
    <div><b>Patient</b>Jordan Sample</div>
    <div><b>Report no.</b>DEMO-0000-21</div>
    <div><b>Date of birth</b>01.01.1988</div>
    <div><b>Collected</b>02.12.2026 07:50</div>
    <div><b>Requested by</b>Dr. R. Example</div>
    <div><b>Reported</b>03.12.2026 15:05</div>
  </div>
  <table>
    <tr><th>Test</th><th>Result</th><th>Unit</th><th>Reference range</th></tr>
    <tr id="row-tsh"><td>TSH</td><td class="h"><span class="tgt" id="t-val">4.9<span class="flag">H</span></span></td><td>mIU/L</td><td><span class="tgt" id="t-ref">0.4 – 4.0</span></td></tr>
    <tr><td>Free T4</td><td class="v">1.1</td><td>ng/dL</td><td>0.8 – 1.8</td></tr>
    <tr><td>Free T3</td><td class="v">3.1</td><td>pg/mL</td><td>2.3 – 4.2</td></tr>
  </table>
  <div class="note">Comment: TSH slightly above reference range. Free T4 within range.<br>Repeat in 6–8 weeks if clinically indicated.</div>
  <div class="sign"><div class="sig">Validated by: R. Example, MD</div><div class="sig">Page 1 of 1</div></div>
  <div class="foot"><span>Fictional sample report for illustration only. Not a real patient.</span><span>DEMO</span></div>
  {ink}
</div>
"""

_DESK_CSS = """
  html, body { width: 1500px; height: 2000px; overflow: hidden; }
  body { background: radial-gradient(ellipse 80% 60% at 60% 30%, #d6cfc2 0%, #b6ad9f 55%, #8c8376 100%); }
  .grain { position: absolute; inset: 0; opacity: .18;
    background-image: repeating-linear-gradient(97deg, rgba(90,70,50,.25) 0 2px, transparent 2px 9px),
                      repeating-linear-gradient(7deg, rgba(255,255,255,.12) 0 1px, transparent 1px 13px); }
  #paper { box-shadow: 0 30px 60px -20px rgba(40,30,20,.55), 0 2px 6px rgba(40,30,20,.25); }
  #paper::after { content: ""; position: absolute; inset: 0; pointer-events: none;
    background: linear-gradient(115deg, rgba(255,255,255,0) 40%, rgba(255,255,255,.32) 55%, rgba(0,0,0,.06) 100%); }
"""


def sheet_page(desk=False, ink=""):
    """Standalone page. desk=False: the flat paper at (0, 0), 1210x1660 (viewport = paper).
    desk=True: a phone photo of it on a desk (1500x2000), the paper turned a little."""
    if desk:
        pos = "left:145px;top:170px;transform:rotate(2.2deg) skewX(-0.5deg);transform-origin:50% 50%"
        css = _SHEET_CSS + _DESK_CSS
        pre = '<div class="grain"></div>'
    else:
        pos = "left:0;top:0"
        css = _SHEET_CSS + "html, body { width: 1210px; height: 1660px; overflow: hidden; background: transparent; }"
        pre = ""
    ink_html = f'<div class="ink">{ink}</div>' if ink else ""
    return ('<!doctype html><html><head><meta charset="utf-8"><!-- fictional sample, episode 21 --><style>'
            + css + "</style></head><body>" + pre + _SHEET_BODY.replace("{pos}", pos).replace("{ink}", ink_html)
            + "</body></html>")
