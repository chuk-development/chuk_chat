"""Episode-17-only pieces.

draft()        the hook's paper: a crumpled sheet with "Dear Mark," and struck-out lines.
               Generic, unbranded paper on the canvas (series rule for s01), not app UI.
record_panel() Supabase's row editor side panel (light), the 9:16 server view. Copied
               unchanged from chuk-12-memory/_work/ui12.py (episode 12 rebuilt and checked it);
               kept here because episodes must not import each other.
"""
from chukvid.core import esc

# crease sets: (angle, position %) pairs, a different fold pattern per sheet
_CREASES = [
    [(112, 38), (64, 57), (170, 22), (22, 71)],
    [(98, 61), (35, 30), (150, 47), (78, 18)],
    [(125, 28), (58, 66), (5, 44), (140, 80)],
]
# jagged outline of a sheet that was crumpled and smoothed flat again (% of the box)
_OUTLINES = [
    "1% 2%, 24% 0%, 47% 1.5%, 71% 0.2%, 99% 1.4%, 98% 27%, 100% 52%, 98.4% 78%, 99.5% 99%, 72% 98%, 49% 100%, 23% 98.6%, 0.5% 99.5%, 1.8% 74%, 0% 49%, 1.4% 23%",
    "0.4% 0.8%, 26% 1.8%, 52% 0%, 77% 1.2%, 100% 0.3%, 98.6% 24%, 99.8% 50%, 98.2% 76%, 100% 98.8%, 75% 100%, 50% 98.4%, 26% 99.6%, 0.2% 98.6%, 1.6% 75%, 0.3% 51%, 1.9% 26%",
    "1.6% 0.2%, 25% 1.4%, 50% 0.3%, 74% 1.6%, 98.8% 0%, 100% 25%, 98.5% 49%, 99.9% 74%, 98.6% 100%, 73% 98.5%, 48% 99.8%, 24% 98.2%, 0% 99.2%, 1.3% 76%, 0.1% 50%, 1.7% 24%",
]

PIECES_CSS = """
.dr-w { position: absolute; filter: drop-shadow(0 18px 22px rgba(0,0,0,0.22)); }
.dr { position: absolute; inset: 0; }
.dr-t { position: absolute; left: 0; right: 0; font-family: 'Newsreader', serif; font-weight: 600; color: @INK@; white-space: nowrap; }
.dr-s { color: #4A3B30; }
.dr-k { position: relative; display: inline-block; }
.dr-x { position: absolute; left: -10px; right: -10px; top: 54%; height: 0; border-top: 5px solid #2A1F17; border-radius: 3px; transform-origin: 0 50%; transform: rotate(-1.2deg); }
/* server side: row editor panel (9:16), from chuk-12-memory/_work/ui12.py */
.rp-f { padding: 22px 32px 0; }
.rp-l { display: flex; align-items: baseline; gap: 14px; font-size: 34px; line-height: 44px; color: #11181C; white-space: nowrap; }
.rp-l b { font-weight: 600; }
.rp-l span { color: #889096; }
.rp-v { margin-top: 10px; padding: 12px 18px; border: 1px solid #DFE3E8; border-radius: 10px; background: #F8F9FA; font-family: 'ChukMono', monospace;
  font-size: 34px; line-height: 48px; color: #11181C; font-variant-ligatures: none; white-space: pre-wrap; word-break: break-all; }
.rp-last { padding-bottom: 28px; }
"""


def _paper(i):
    g = []
    for ang, pos in _CREASES[i % 3]:
        g.append(f"linear-gradient({ang}deg, transparent {pos - 2.5}%, rgba(60,40,20,0.07) {pos - 0.4}%, "
                 f"rgba(255,255,255,0.75) {pos + 0.3}%, transparent {pos + 3}%)")
    g.append("radial-gradient(ellipse at 28% 72%, rgba(60,40,20,0.06), transparent 62%)")
    g.append("radial-gradient(ellipse at 76% 22%, rgba(60,40,20,0.05), transparent 55%)")
    return ", ".join(g) + ", #FBF7EF"


def draft(id_, i, left, top, w, h, rot, lines, pad, head_size, line_size):
    """A sheet. lines: [(text, struck)] under "Dear Mark,". Ids: {id_} (wrapper, rotate/move it),
    {id_}-x{k} (strike strokes, animate scaleX 0 -> 1)."""
    lh = round(line_size * 1.45)
    y = pad
    parts = [f'<div class="dr-t" style="top:{y}px;left:{pad}px;font-size:{head_size}px;line-height:{round(head_size * 1.2)}px">Dear Mark,</div>']
    y += round(head_size * 1.2) + round(line_size * 0.6)
    for k, (text, struck) in enumerate(lines):
        x = f'<span class="dr-x" id="{id_}-x{k}"></span>' if struck else ""
        parts.append(f'<div class="dr-t dr-s" style="top:{y}px;left:{pad}px;font-size:{line_size}px;line-height:{lh}px">'
                     f'<span class="dr-k">{esc(text)}{x}</span></div>')
        y += lh
    return (f'<div class="dr-w" id="{id_}" style="left:{left}px;top:{top}px;width:{w}px;height:{h}px;transform:rotate({rot}deg)">'
            f'<div class="dr" style="background:{_paper(i)};clip-path:polygon({_OUTLINES[i % 3]})">{"".join(parts)}</div></div>')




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
