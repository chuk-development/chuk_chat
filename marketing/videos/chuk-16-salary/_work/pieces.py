"""Episode 16 only: the generic paper pieces of the hook (no app UI, no brand).

A ruled notepad page with the numbers, a sticky note and a torn slip with a crossed-out
opening line. Plain paper on the 08 canvas: off-white / tan paper, ink text in Newsreader,
neutral black shadow only. Strike lines are SVG strokes drawn on with stroke-dashoffset.
"""
from chukvid.core import esc

CSS = """
.pp { position: absolute; background: #FBF8F2; border-radius: 6px; box-shadow: 0 22px 44px -22px rgba(0,0,0,0.38), 0 0 0 1px rgba(42,31,23,0.06); }
.pp-pad { background-image: repeating-linear-gradient(to bottom, transparent 0, transparent calc(var(--lh) - 2px), @GRID@ calc(var(--lh) - 2px), @GRID@ var(--lh)); background-position: 0 var(--top); }
.pp-pad::before { content: ''; position: absolute; top: 0; bottom: 0; left: var(--margin); width: 2px; background: #E2C9B8; }
.pp-holes { position: absolute; left: 0; right: 0; top: 0; height: 30px; border-radius: 6px 6px 0 0; background: #EDE3D3; }
.pp-t { position: absolute; font-family: 'Newsreader', serif; font-weight: 600; color: @INK@; white-space: nowrap; letter-spacing: -0.005em; }
.pp-soft { color: @SOFT@; }
.pp-sticky { background: #E8D4B0; border-radius: 3px; }
.pp-strike { position: absolute; overflow: visible; pointer-events: none; }
.pp-strike path { fill: none; stroke: @INK@; stroke-linecap: round; stroke-linejoin: round; }
"""


def notepad(id_, x, y, w, h, lines, lh, size, margin, strike_line=None, rot=0.0):
    """Ruled page. lines: [(text, soft)]; text sits on the rule of row i+1.
    strike_line: index of the line that gets crossed out (an SVG path drawn over it)."""
    top0 = 30 + lh                                   # first rule under the binding strip
    rows = []
    for i, (t, soft) in enumerate(lines):
        ty = top0 + i * lh - size * 1.02
        cls = "pp-t pp-soft" if soft else "pp-t"
        rows.append(f'<div class="{cls}" id="{id_}-t{i}" style="left:{margin + 26}px;top:{ty:.0f}px;font-size:{size}px;line-height:{size * 1.1:.0f}px">{esc(t)}</div>')
    strike = ""
    if strike_line is not None:
        t = lines[strike_line][0]
        sw = len(t) * size * 0.47 + 30
        sy = top0 + strike_line * lh - size * 0.42
        sx = margin + 12
        d = f"M0 {size * 0.10:.1f} C {sw * 0.3:.1f} {-size * 0.06:.1f}, {sw * 0.6:.1f} {size * 0.16:.1f}, {sw:.1f} {-size * 0.02:.1f}"
        d2 = f"M{sw * 0.03:.1f} {size * 0.24:.1f} C {sw * 0.35:.1f} {size * 0.12:.1f}, {sw * 0.7:.1f} {size * 0.30:.1f}, {sw * 0.98:.1f} {size * 0.14:.1f}"
        strike = (f'<svg class="pp-strike" id="{id_}-x" style="left:{sx:.0f}px;top:{sy:.0f}px;width:{sw:.0f}px;height:{size * 0.4:.0f}px" '
                  f'viewBox="0 0 {sw:.0f} {size * 0.4:.0f}"><path id="{id_}-x0" d="{d}" stroke-width="{size * 0.07:.1f}"/>'
                  f'<path id="{id_}-x1" d="{d2}" stroke-width="{size * 0.06:.1f}"/></svg>')
    return (f'<div class="pp pp-pad" id="{id_}" style="left:{x}px;top:{y}px;width:{w}px;height:{h}px;'
            f'--lh:{lh}px;--top:{top0 - lh + 30}px;--margin:{margin}px;transform:rotate({rot}deg)">'
            f'<div class="pp-holes"></div>{"".join(rows)}{strike}</div>')


def sticky(id_, x, y, w, lines, size, rot=0.0):
    """Square sticky note, lines centred."""
    lh = round(size * 1.18)
    top = (w - len(lines) * lh) / 2
    rows = "".join(f'<div class="pp-t" style="left:0;right:0;text-align:center;top:{top + i * lh:.0f}px;font-size:{size}px;line-height:{lh}px">{esc(t)}</div>'
                   for i, t in enumerate(lines))
    return (f'<div class="pp pp-sticky" id="{id_}" style="left:{x}px;top:{y}px;width:{w}px;height:{w}px;transform:rotate({rot}deg)">'
            f'{rows}</div>')


def slip(id_, x, y, w, h, text, size, rot=0.0):
    """Torn slip with one opening line, crossed out (SVG strike over it)."""
    tw = len(text) * size * 0.46
    ty = (h - size * 1.1) / 2
    d = f"M0 {size * 0.14:.1f} C {tw * 0.3:.1f} {-size * 0.02:.1f}, {tw * 0.65:.1f} {size * 0.22:.1f}, {tw:.1f} {size * 0.04:.1f}"
    return (f'<div class="pp" id="{id_}" style="left:{x}px;top:{y}px;width:{w}px;height:{h}px;transform:rotate({rot}deg);'
            f'clip-path:polygon(0 0,100% 0,100% 100%,96% 92%,91% 100%,86% 93%,80% 100%,74% 94%,68% 100%,0 100%)">'
            f'<div class="pp-t pp-soft" style="left:34px;top:{ty:.0f}px;font-size:{size}px;line-height:{size * 1.1:.0f}px">{esc(text)}</div>'
            f'<svg class="pp-strike" id="{id_}-x" style="left:26px;top:{ty + size * 0.42:.0f}px;width:{tw:.0f}px;height:{size * 0.3:.0f}px" '
            f'viewBox="0 0 {tw:.0f} {size * 0.3:.0f}"><path id="{id_}-x0" d="{d}" stroke-width="{size * 0.07:.1f}"/></svg></div>')


def strike_js(sel, t, dur=0.45):
    """Draw an SVG stroke on: stroke-dasharray from its length (measured in the page)."""
    return (f"document.querySelectorAll('{sel}').forEach(function (p) {{ var L = p.getTotalLength(); "
            f"p.style.strokeDasharray = L; p.style.strokeDashoffset = L; }});\n"
            f"  tl.to('{sel}', {{ strokeDashoffset: 0, duration: {dur}, stagger: 0.18, ease: 'power2.inOut' }}, {t:.2f});")
