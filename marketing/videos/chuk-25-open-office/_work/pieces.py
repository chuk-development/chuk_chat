"""Episode 25 pieces that are NOT app UI: the open office on the canvas.

The office follows the no-people grammar of 08: no people, only simple shapes in the canvas
palette (tan desks, ink monitor bezels). The "other" chat window is fully generic on purpose:
no name, no logo, no brand colours, no layout copied from any real product (UWG section 6).
It is a paper-white card with a blank title pill, plain bubbles in a light tan, an input line
and a square send key in the series' soft brown. Sizes are in base px; scale with zoom.
"""
from chukvid.core import esc

GW_W, GW_H = 420, 290          # the generic window
BEZ = 10                       # monitor bezel around it
MON_W, MON_H = GW_W + 2 * BEZ, GW_H + 2 * BEZ
NECK, FOOT, TOP_H, LEG = 34, 8, 20, 140
DESK_W = 520
DESK_H = MON_H + NECK + FOOT + TOP_H + LEG

CSS = """
.gw { position: absolute; width: 420px; height: 290px; background: #FFFDF8; border-radius: 8px; overflow: hidden;
  display: flex; flex-direction: column; font-family: 'ChukMono', monospace; font-variant-ligatures: none; color: @INK@; }
.gw-head { flex: none; height: 30px; border-bottom: 1px solid rgba(42,31,23,0.12); display: flex; align-items: center; padding: 0 14px; }
.gw-pill { width: 96px; height: 8px; border-radius: 4px; background: rgba(42,31,23,0.14); }
.gw-msgs { flex: 1; min-height: 0; display: flex; flex-direction: column; justify-content: flex-end; align-items: flex-end;
  gap: 8px; padding: 10px 12px 2px; overflow: hidden; }
.gw-b { flex: none; max-width: 88%; padding: 6px 10px; border-radius: 10px; background: #EFE6D8; font-size: 17px; line-height: 1.35; }
.gw-in { flex: none; position: relative; margin: 8px 10px 10px; height: 44px; border: 1.5px solid rgba(42,31,23,0.25);
  border-radius: 10px; display: flex; align-items: center; padding: 0 44px 0 10px; font-size: 17px; white-space: nowrap; overflow: hidden; }
.gw-caret { display: inline-block; width: 2px; height: 1.15em; margin-left: 1px; background: @INK@; vertical-align: -0.2em; }
.gw-send { position: absolute; right: 7px; top: 7px; width: 28px; height: 28px; border-radius: 7px; background: @SOFT@;
  display: flex; align-items: center; justify-content: center; }
.gw-send svg { width: 16px; height: 16px; display: block; }
.mon { position: absolute; width: 440px; height: 310px; border-radius: 14px; background: #3B2F27;
  box-shadow: 0 22px 40px -26px rgba(0,0,0,0.5); }
.mon .gw { left: 10px; top: 10px; }
.desk { position: absolute; left: 0; top: 0; width: 520px; transform-origin: 0 0; }
.d-neck { position: absolute; width: 26px; background: #B9A68C; }
.d-foot { position: absolute; width: 120px; height: 8px; border-radius: 4px; background: #A8957B; }
.d-top { position: absolute; left: 0; width: 520px; height: 20px; border-radius: 4px; background: @TAN@; border-bottom: 5px solid #C4AF92; }
.d-leg { position: absolute; width: 16px; background: #C4AF92; }
.d-mug { position: absolute; width: 26px; height: 30px; border-radius: 3px 3px 6px 6px; background: #C4AF92; }
.d-mug::after { content: ''; position: absolute; right: -9px; top: 7px; width: 9px; height: 13px; border: 3px solid #C4AF92;
  border-left: none; border-radius: 0 7px 7px 0; }
.d-plate { position: absolute; z-index: 2; height: 34px; padding: 0 14px; border-radius: 5px; background: @INK@; color: @CANVAS@;
  font-family: 'Ubuntu', sans-serif; font-weight: 500; font-size: 20px; line-height: 34px; white-space: nowrap; }
.d-paper { position: absolute; width: 70px; height: 10px; border-radius: 2px; background: #FFFDF8; transform: rotate(-4deg); }
"""

# a plain arrow (stroke shapes), drawn, never a text glyph
ARROW = ('<svg viewBox="0 0 16 16" fill="none" stroke="#FFFDF8" stroke-width="2" stroke-linecap="round" '
         'stroke-linejoin="round"><path d="M3 8h10M9 4l4 4-4 4"/></svg>')


def gw(id_, history=(), new=None, zoom=None, cls=""):
    """The generic chat window. history: bubbles already there. new: the bubble that appears
    on send (hidden until then). Ids: {id_}, -msgs, -nb (new bubble), -t (typed), -c (caret), -s (send)."""
    z = f"zoom:{zoom};" if zoom else ""
    bubbles = "".join(f'<div class="gw-b">{esc(h)}</div>' for h in history)
    if new:
        bubbles += f'<div class="gw-b" id="{id_}-nb" style="display:none">{esc(new)}</div>'
    st = f' style="{z}"' if z else ""
    return (f'<div class="gw {cls}" id="{id_}"{st}>'
            f'<div class="gw-head"><span class="gw-pill"></span></div>'
            f'<div class="gw-msgs" id="{id_}-msgs">{bubbles}</div>'
            f'<div class="gw-in"><span id="{id_}-t"></span><span class="gw-caret" id="{id_}-c" style="opacity:0"></span>'
            f'<span class="gw-send" id="{id_}-s">{ARROW}</span></div></div>')


def gw_js(id_, text, t0, cps=18, send=True):
    """Type `text` into the input from t0, then send it: the new bubble shows. Returns (js, end)."""
    js = [f"tl.set('#{id_}-c', {{ opacity: 1 }}, {t0 - 0.15:.2f});",
          f"var e_{id_.replace('-', '_')} = hfType(tl, document.getElementById('{id_}-t'), {text!r}, {t0:.2f}, {cps});"]
    end = t0 + len(text) / cps
    if send:
        ts = end + 0.3
        js += [f"tl.to('#{id_}-s', {{ scale: 0.86, duration: 0.07 }}, {ts:.2f});",
               f"tl.to('#{id_}-s', {{ scale: 1, duration: 0.12 }}, {ts + 0.07:.2f});",
               f"tl.set('#{id_}-t', {{ display: 'none' }}, {ts + 0.1:.2f});",
               f"tl.set('#{id_}-nb', {{ display: 'block' }}, {ts + 0.1:.2f});",
               f"tl.fromTo('#{id_}-nb', {{ opacity: 0, y: 14 }}, {{ opacity: 1, y: 0, duration: 0.3, ease: 'power3.out' }}, {ts + 0.1:.2f});"]
        end = ts + 0.4
    return "\n  ".join(js), end


def desk(id_, cx, top, scale, window_html, plate=None, mug=False, paper=False):
    """One desk, front view: monitor (bezel + the generic window), stand, tabletop, two legs.
    cx/top in video px; everything inside in base px, scaled with a transform."""
    mx = (DESK_W - MON_W) / 2
    y_neck = MON_H
    y_foot = MON_H + NECK
    y_top = y_foot + FOOT
    y_leg = y_top + TOP_H
    extra = ""
    if mug:
        extra += f'<div class="d-mug" style="left:{DESK_W - 92}px;top:{y_top - 30}px"></div>'
    if paper:
        extra += f'<div class="d-paper" style="left:40px;top:{y_top - 10}px"></div>'
    if plate:
        # a name plate standing on the front edge of the desk (a label, no person)
        extra += f'<div class="d-plate" id="{id_}-plate" style="left:34px;top:{y_top - 12}px">{esc(plate)}</div>'
    return (f'<div class="desk" id="{id_}" style="left:{cx - DESK_W * scale / 2:.1f}px;top:{top:.1f}px;'
            f'transform:scale({scale})">'
            f'<div class="d-leg" style="left:34px;top:{y_leg}px;height:{LEG}px"></div>'
            f'<div class="d-leg" style="left:{DESK_W - 50}px;top:{y_leg}px;height:{LEG}px"></div>'
            f'<div class="d-neck" style="left:{(DESK_W - 26) / 2}px;top:{y_neck}px;height:{NECK}px"></div>'
            f'<div class="d-foot" style="left:{(DESK_W - 120) / 2}px;top:{y_foot}px"></div>'
            f'<div class="d-top" style="top:{y_top}px"></div>'
            f'<div class="mon" style="left:{mx}px;top:0">{window_html}</div>{extra}</div>')
