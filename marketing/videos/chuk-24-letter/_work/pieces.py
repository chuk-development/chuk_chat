"""Episode-24-only pieces.

greeting_card() the hook's paper: an open, empty greeting card. "Dad," is written and
                crossed out, then a second try, crossed out too. Generic, unbranded paper on the
                canvas (series rule for s01), not app UI. Neutral black shadow only.
envelope()      a blank envelope behind the card (paper, no stamp, no address).
strike_js()     draws an SVG strike stroke on (stroke-dashoffset), as in episode 16.
record_panel()  Supabase's row editor side panel (light), the 9:16 server view. Copied
                unchanged from chuk-17-resignation/_work/pieces.py (from episode 12's ui12.py);
                kept here because episodes must not import each other.
"""
from chukvid.core import esc

PIECES_CSS = """
.gc-w { position: absolute; filter: drop-shadow(0 22px 26px rgba(0,0,0,0.22)); }
.gc-p { position: absolute; background: #FBF7EF; }
.gc-t { position: absolute; font-family: 'Newsreader', serif; font-weight: 600; color: @INK@; white-space: nowrap; }
.gc-k { position: absolute; overflow: hidden; }
.gc-strike { position: absolute; overflow: visible; pointer-events: none; }
.gc-strike path { fill: none; stroke: @INK@; stroke-linecap: round; stroke-linejoin: round; }
.ev { position: absolute; background: #E9DCC6; border-radius: 6px; box-shadow: 0 20px 40px -22px rgba(0,0,0,0.35); overflow: hidden; }
.ev svg { position: absolute; inset: 0; }
""" + """
/* server side: row editor panel (9:16), from chuk-12-memory/_work/ui12.py */
.rp-f { padding: 22px 32px 0; }
.rp-l { display: flex; align-items: baseline; gap: 14px; font-size: 34px; line-height: 44px; color: #11181C; white-space: nowrap; }
.rp-l b { font-weight: 600; }
.rp-l span { color: #889096; }
.rp-v { margin-top: 10px; padding: 12px 18px; border: 1px solid #DFE3E8; border-radius: 10px; background: #F8F9FA; font-family: 'ChukMono', monospace;
  font-size: 34px; line-height: 48px; color: #11181C; font-variant-ligatures: none; white-space: pre-wrap; word-break: break-all; }
.rp-last { padding-bottom: 28px; }
"""


def _strike_svg(id_, x, y, w, size):
    """Two hand-drawn strokes over a word of width w (px), top-left at x, y (the text line)."""
    h = size * 0.4
    sy = y + size * 0.42
    d = f"M0 {size * 0.12:.1f} C {w * 0.3:.1f} {-size * 0.04:.1f}, {w * 0.62:.1f} {size * 0.2:.1f}, {w:.1f} {size * 0.02:.1f}"
    d2 = f"M{w * 0.04:.1f} {size * 0.26:.1f} C {w * 0.36:.1f} {size * 0.12:.1f}, {w * 0.7:.1f} {size * 0.32:.1f}, {w * 0.97:.1f} {size * 0.16:.1f}"
    return (f'<svg class="gc-strike" id="{id_}" style="left:{x - 12:.0f}px;top:{sy:.0f}px;width:{w + 24:.0f}px;height:{h:.0f}px" '
            f'viewBox="-12 0 {w + 24:.0f} {h:.0f}"><path id="{id_}-0" d="{d}" stroke-width="{size * 0.075:.1f}"/>'
            f'<path id="{id_}-1" d="{d2}" stroke-width="{size * 0.06:.1f}"/></svg>')


def greeting_card(id_, x, y, w, h, rot, vertical, tries, size):
    """An open greeting card. Landscape: two panels side by side (fold in the middle);
    vertical: top and bottom panels (fold across). The writing sits on the second panel.
    tries: [(text, text_width_px)] lines, each crossed out. Ids: {id_}-w{k} (writing reveal,
    animate width), {id_}-x{k}-0/1 (strike paths)."""
    if vertical:
        p1 = (0, 0, w, h / 2)
        p2 = (0, h / 2, w, h / 2)
        shade1 = "linear-gradient(180deg, #F3EDE2 0%, #EFE7DA 88%, #E4D9C8 100%)"
        shade2 = "linear-gradient(180deg, #E8DECF 0%, #F6F1E8 9%, #FBF7EF 30%)"
    else:
        p1 = (0, 0, w / 2, h)
        p2 = (w / 2, 0, w / 2, h)
        shade1 = "linear-gradient(90deg, #F3EDE2 0%, #EFE7DA 88%, #E4D9C8 100%)"
        shade2 = "linear-gradient(90deg, #E8DECF 0%, #F6F1E8 9%, #FBF7EF 30%)"
    pad = round(size * 1.0)
    lh = round(size * 1.6)
    tx, ty = p2[0] + pad, p2[1] + pad
    rows = []
    for k, (text, tw) in enumerate(tries):
        yk = ty + k * lh
        rows.append(f'<div class="gc-k" id="{id_}-w{k}" style="left:{tx - 4}px;top:{yk}px;width:{tw + 12}px;height:{round(size * 1.3)}px">'
                    f'<div class="gc-t" style="left:4px;top:0;font-size:{size}px;line-height:{round(size * 1.2)}px">{esc(text)}</div></div>')
        rows.append(_strike_svg(f"{id_}-x{k}", tx, yk, tw, size))
    panels = (f'<div class="gc-p" style="left:{p1[0]}px;top:{p1[1]}px;width:{p1[2]}px;height:{p1[3]}px;background:{shade1};border-radius:{"10px 10px 0 0" if vertical else "10px 0 0 10px"}"></div>'
              f'<div class="gc-p" style="left:{p2[0]}px;top:{p2[1]}px;width:{p2[2]}px;height:{p2[3]}px;background:{shade2};border-radius:{"0 0 10px 10px" if vertical else "0 10px 10px 0"}"></div>')
    return (f'<div class="gc-w" id="{id_}" style="left:{x}px;top:{y}px;width:{w}px;height:{h}px;transform:rotate({rot}deg)">'
            f'{panels}{"".join(rows)}</div>')


def envelope(id_, x, y, w, h, rot):
    """Blank envelope, back side: the flap as two soft folds. No stamp, no address."""
    return (f'<div class="ev" id="{id_}" style="left:{x}px;top:{y}px;width:{w}px;height:{h}px;transform:rotate({rot}deg)">'
            f'<svg viewBox="0 0 {w} {h}" preserveAspectRatio="none">'
            f'<path d="M0 0 L{w / 2:.0f} {h * 0.55:.0f} L{w} 0" fill="#E2D3BA" stroke="#D2BFA2" stroke-width="3"/>'
            f'<path d="M0 {h} L{w * 0.42:.0f} {h * 0.48:.0f} M{w} {h} L{w * 0.58:.0f} {h * 0.48:.0f}" fill="none" stroke="#D8C7AC" stroke-width="3"/>'
            f'</svg></div>')


def strike_js(sel, t, dur=0.45):
    """Draw SVG strokes on: stroke-dasharray from their length (measured in the page)."""
    return (f"document.querySelectorAll('{sel}').forEach(function (p) {{ var L = p.getTotalLength(); "
            f"p.style.strokeDasharray = L; p.style.strokeDashoffset = L; }});\n"
            f"  tl.to('{sel}', {{ strokeDashoffset: 0, duration: {dur}, stagger: 0.16, ease: 'power2.inOut' }}, {t:.2f});")


def record_panel(id_, table, row_label, fields, left, top, width, icon_svg):
    """Supabase row editor side panel (light). fields: [(name, type, value_html)]."""
    fs = []
    for i, (n, t, v) in enumerate(fields):
        last = " rp-last" if i == len(fields) - 1 else ""
        fs.append(f'<div class="rp-f{last}" id="{id_}-f{i}"><div class="rp-l"><b>{esc(n)}</b><span>{esc(t)}</span></div>'
                  f'<div class="rp-v" id="{id_}-v{i}">{v}</div></div>')
    return (f'<div class="sb-card" id="{id_}" style="left:{left}px;top:{top}px;width:{width}px">'
            f'<div class="sb-bar">{icon_svg}<span class="sb-name">{esc(table)}</span><span class="sb-tag">{esc(row_label)}</span></div>'
            f'{"".join(fs)}</div>')
