"""Episode 23 only: the generic paper pieces of the hook (no app UI, no brand).

Letters from the landlord: a typed letter with the €450 line underlined, a second notice
behind it, a plain envelope and a sticky note. Plain paper on the 08 canvas: off-white /
tan paper, ink text in Newsreader, neutral black shadow only. The underline and the strike
are SVG strokes drawn on with stroke-dashoffset (same way as episode 16's pieces).
The sidebar (real app UI) is in sidebar.py.
"""
from chukvid.core import esc

CSS = """
.pp { position: absolute; background: #FBF8F2; border-radius: 6px; box-shadow: 0 22px 44px -22px rgba(0,0,0,0.38), 0 0 0 1px rgba(42,31,23,0.06); }
.pp-t { position: absolute; font-family: 'Newsreader', serif; font-weight: 600; color: @INK@; white-space: nowrap; letter-spacing: -0.005em; }
.pp-soft { color: @SOFT@; }
.pp-rule { position: absolute; height: 2px; background: @GRID@; }
.pp-sticky { background: #E8D4B0; border-radius: 3px; }
.pp-env { background: #EFE4D2; }
.pp-flap { position: absolute; left: 0; top: 0; overflow: visible; }
.pp-flap path { fill: none; stroke: #D9C7AE; stroke-width: 3; stroke-linejoin: round; }
.pp-stamp { position: absolute; border: 3px dashed #CDB79A; border-radius: 4px; }
.pp-mark { position: absolute; overflow: visible; pointer-events: none; }
.pp-mark path { fill: none; stroke: @INK@; stroke-linecap: round; stroke-linejoin: round; }
"""


def _wavy(w, h, lift=0.0):
    """A hand-drawn line across w px (one gentle S), used for underline and strike."""
    return (f"M0 {h * (0.55 + lift):.1f} C {w * 0.3:.1f} {h * (0.2 + lift):.1f}, "
            f"{w * 0.62:.1f} {h * (0.85 + lift):.1f}, {w:.1f} {h * (0.45 + lift):.1f}")


def letter(id_, x, y, w, h, lines, size, lh, pad, mark=None, rot=0.0):
    """A typed letter. lines: [(text, soft)] from the top; None = blank line.
    mark: (line index, kind) where kind 'under' draws an underline below the line and
    'strike' a line through it. Ids: {id_}, {id_}-t{i}, {id_}-m (the mark svg)."""
    rows, top = [], pad
    for i, ln in enumerate(lines):
        if ln is not None:
            t, soft = ln
            cls = "pp-t pp-soft" if soft else "pp-t"
            rows.append(f'<div class="{cls}" id="{id_}-t{i}" style="left:{pad}px;top:{top + i * lh:.0f}px;'
                        f'font-size:{size}px;line-height:{lh}px">{esc(t)}</div>')
    mk = ""
    if mark:
        i, kind = mark
        t = lines[i][0]
        mw = len(t) * size * 0.47 + 16
        mh = size * 0.3
        my = top + i * lh + (lh * 0.78 if kind == "under" else lh * 0.5 - mh * 0.55)
        mk = (f'<svg class="pp-mark" id="{id_}-m" style="left:{pad - 8}px;top:{my:.0f}px;width:{mw:.0f}px;height:{mh:.0f}px" '
              f'viewBox="0 0 {mw:.0f} {mh:.0f}"><path d="{_wavy(mw, mh)}" stroke-width="{size * 0.075:.1f}"/></svg>')
    return (f'<div class="pp" id="{id_}" style="left:{x}px;top:{y}px;width:{w}px;height:{h}px;transform:rotate({rot}deg)">'
            f'{"".join(rows)}{mk}</div>')


def envelope(id_, x, y, w, h, lines, size, rot=0.0):
    """A plain window-less envelope seen from the front: flap fold lines, a stamp box,
    the address lines (fictional) left of centre."""
    lh = round(size * 1.25)
    top = h * 0.5
    rows = "".join(f'<div class="pp-t pp-soft" style="left:{w * 0.3:.0f}px;top:{top + i * lh:.0f}px;font-size:{size}px;'
                   f'line-height:{lh}px">{esc(t)}</div>' for i, t in enumerate(lines))
    flap = (f'<svg class="pp-flap" style="width:{w}px;height:{h}px" viewBox="0 0 {w} {h}">'
            f'<path d="M6 8 L{w / 2:.0f} {h * 0.42:.0f} L{w - 6} 8"/></svg>')
    stamp = f'<div class="pp-stamp" style="right:{w * 0.06:.0f}px;top:{h * 0.1:.0f}px;width:{w * 0.13:.0f}px;height:{w * 0.15:.0f}px"></div>'
    return (f'<div class="pp pp-env" id="{id_}" style="left:{x}px;top:{y}px;width:{w}px;height:{h}px;transform:rotate({rot}deg)">'
            f'{flap}{stamp}{rows}</div>')


def sticky(id_, x, y, w, lines, size, rot=0.0):
    """Square sticky note, lines centred (episode 16's sticky)."""
    lh = round(size * 1.18)
    top = (w - len(lines) * lh) / 2
    rows = "".join(f'<div class="pp-t" style="left:0;right:0;text-align:center;top:{top + i * lh:.0f}px;font-size:{size}px;line-height:{lh}px">{esc(t)}</div>'
                   for i, t in enumerate(lines))
    return (f'<div class="pp pp-sticky" id="{id_}" style="left:{x}px;top:{y}px;width:{w}px;height:{w}px;transform:rotate({rot}deg)">'
            f'{rows}</div>')


def draw_js(sel, t, dur=0.45):
    """Draw an SVG stroke on: stroke-dasharray from its length (measured in the page)."""
    return (f"document.querySelectorAll('{sel}').forEach(function (p) {{ var L = p.getTotalLength(); "
            f"p.style.strokeDasharray = L; p.style.strokeDashoffset = L; }});\n"
            f"  tl.to('{sel}', {{ strokeDashoffset: 0, duration: {dur}, stagger: 0.18, ease: 'power2.inOut' }}, {t:.2f});")
