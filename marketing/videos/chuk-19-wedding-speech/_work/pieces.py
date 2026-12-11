"""Episode 19 pieces: the paper on the canvas (s01) and the Supabase row editor panel (9:16).

The paper is generic and unbranded: ruled index cards (one red head rule, blue rules, like
any stationery card) and one sticky note. No app UI here.
record_panel() is the light row-editor side panel of episode 12 (`chuk-12-memory/_work/ui12.py`),
copied so this episode does not import another episode's code.
"""
from chukvid.core import esc

PAPER = "#FBF8F0"
RULE = "#C9D3DC"
HEAD = "#D9978C"
STICKY = "#EFDC95"
PEN = "#3A2E24"

CSS = f"""
.ix {{ position: absolute; background: {PAPER}; border-radius: 6px; overflow: hidden;
  box-shadow: 0 22px 44px -20px rgba(0,0,0,0.38), 0 1px 2px rgba(0,0,0,0.10); }}
.ix-head {{ position: absolute; left: 0; right: 0; height: 2px; background: {HEAD}; }}
.ix-rule {{ position: absolute; left: 0; right: 0; height: 1.5px; background: {RULE}; }}
.ix-t {{ position: absolute; font-family: 'Newsreader', serif; font-weight: 600; color: {PEN}; white-space: nowrap; }}
.ix-x {{ position: absolute; height: 4px; border-radius: 2px; background: {PEN}; transform-origin: 0 50%; }}
.stk {{ position: absolute; background: {STICKY}; border-radius: 3px;
  box-shadow: 0 18px 34px -16px rgba(0,0,0,0.40), 0 1px 2px rgba(0,0,0,0.10); }}
.stk-t {{ position: absolute; left: 0; right: 0; text-align: center; font-family: 'Newsreader', serif; font-weight: 600; color: {PEN}; white-space: nowrap; }}
.stk-u {{ position: absolute; height: 4px; border-radius: 2px; background: {PEN}; }}

/* row editor side panel (episode 12) */
.rp-f {{ padding: 22px 32px 0; }}
.rp-l {{ display: flex; align-items: baseline; gap: 14px; font-size: 34px; line-height: 44px; color: #11181C; white-space: nowrap; }}
.rp-l b {{ font-weight: 600; }}
.rp-l span {{ color: #889096; }}
.rp-v {{ margin-top: 10px; padding: 12px 18px; border: 1px solid #DFE3E8; border-radius: 10px; background: #F8F9FA; font-family: 'ChukMono', monospace;
  font-size: 34px; line-height: 48px; color: #11181C; font-variant-ligatures: none; white-space: pre-wrap; word-break: break-all; }}
.rp-last {{ padding-bottom: 28px; }}
"""


def index_card(id_, x, y, w, h, rot, lines, fs, struck=()):
    """A ruled index card. lines: text per rule (index 0 sits on the first rule under the
    red head rule). struck: indexes of lines crossed out; each strike is #{id_}-x{i}
    (animate scaleX 0 -> 1 to cross it out on screen)."""
    pitch = round(h / 6.4)
    head_y = round(pitch * 1.35)
    parts = [f'<div class="ix-head" style="top:{head_y}px"></div>']
    for k in range(1, 6):
        parts.append(f'<div class="ix-rule" style="top:{head_y + k * pitch}px"></div>')
    pad = round(w * 0.07)
    for i, t in enumerate(lines):
        base = head_y if i == 0 else head_y + i * pitch       # line 0 is the title on the head rule
        top = base - round(fs * 1.08)
        parts.append(f'<div class="ix-t" id="{id_}-t{i}" style="left:{pad}px;top:{top}px;font-size:{fs}px;line-height:{round(fs * 1.2)}px">{esc(t)}</div>')
        if i in struck:
            wlen = round(len(t) * fs * 0.47)
            parts.append(f'<div class="ix-x" id="{id_}-x{i}" style="left:{pad - 6}px;top:{base - round(fs * 0.42)}px;width:{wlen + 12}px"></div>')
    return (f'<div class="ix" id="{id_}" style="left:{x}px;top:{y}px;width:{w}px;height:{h}px;'
            f'transform:rotate({rot}deg)">{"".join(parts)}</div>')


def sticky(id_, x, y, size, rot, word, sub, fs):
    """A square sticky note: one word, a small line under it, underlined (#{id_}-u)."""
    return (f'<div class="stk" id="{id_}" style="left:{x}px;top:{y}px;width:{size}px;height:{size}px;transform:rotate({rot}deg)">'
            f'<div class="stk-t" style="top:{round(size * 0.22)}px;font-size:{fs}px;line-height:{round(fs * 1.15)}px">{esc(word)}</div>'
            f'<div class="stk-u" id="{id_}-u" style="left:{round(size * 0.18)}px;width:{round(size * 0.64)}px;top:{round(size * 0.22 + fs * 1.2)}px"></div>'
            f'<div class="stk-t" style="top:{round(size * 0.22 + fs * 1.55)}px;font-size:{round(fs * 0.62)}px;line-height:{round(fs * 0.8)}px">{esc(sub)}</div>'
            f'</div>')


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
