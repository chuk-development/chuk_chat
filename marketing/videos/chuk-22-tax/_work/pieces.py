"""Episode 22 only: the hook paper (shoebox + receipts) and the app pieces chukvid.ui lacks.

App pieces, rebuilt from the Flutter widgets (values as in episode 12's ui12.py, copied here,
not imported, so the episodes stay independent):
* FloatingAppBar (lib/widgets/floating_app_bar.dart): 62 px band, back chip 42 at (10,10),
  title pill at x 60 (radius 18, padding 16/11, 15 px w800, iconFg .92), page-colour scrim.
* system_prompt_page.dart, Memory section: ExpressiveSectionHeader (16 w700 primary),
  ExpressiveInfoCard (#2E2E2C r26, info 18, 12 px h1.4), _MaterialTextField (JetBrains Mono 14
  h1.5, fill #2E2E2C, 1 px outlineVariant, r16, focused 2 px primary, expand chip 32 #41413E),
  OutlinedButton "Import from another AI", "N characters", Save changes (52, accent).
* The composer with a workspace selected: chat_ui_desktop.dart _buildSearchBar puts
  WorkspaceSelectionDropdown 8 px after the + button. Selected look
  (workspace_selection_dropdown.dart): height 36, radius 18, padding 0 8, fill displayColor,
  border displayColor .8 at 2 px, AppIcon(displayIcon) 18 white, gap 6, name 13 px white
  (max 80 px, ellipsis), gap 2, keyboard_arrow_down (= HugeIcons arrowDown01) 16 white .7.
  Workspace "Tax": avatarIcon 'work' (Icons.work_outline, Material glyph: no HugeIcon in
  icon_map.dart), avatarColor #14B8A6 (kWorkspaceColors teal).
* Server side, 9:16: record_panel(), the Supabase row editor side panel (same as 12 and 17).
Hook paper: generic, unbranded receipts and a plain cardboard box. No store names, no logos.
"""
import json
from pathlib import Path

from chukvid.core import esc

HERE = Path(__file__).resolve().parent
_ICONS = json.loads((HERE / "gen/icons.json").read_text())


def ic(name, size, color="currentColor", style=""):
    """AppIcon: HugeIcons draw at 0.86 of the box (huge_icon.dart _opticalInset); a Material
    fallback glyph fills its box like Icon."""
    d = _ICONS[name]
    px = size * (0.86 if d["kind"] == "huge" else 1.0)
    return (f'<span class="w-ic" style="width:{size}px;height:{size}px;color:{color};{style}">'
            f'<svg viewBox="{d["viewBox"]}" fill="none" style="width:{px:.2f}px;height:{px:.2f}px">'
            f'{d["inner"]}</svg></span>')


CSS = """
/* ---------- app pages (episode 12 ui12.py) */
.w-page { position: absolute; left: 0; top: 0; overflow: hidden; background: @BG@; color: @FG@; font-family: 'Ubuntu', sans-serif;
  font-size: 14px; line-height: 1.4; letter-spacing: 0.3px; }
.w-ic { display: inline-flex; align-items: center; justify-content: center; flex: none; }
.w-ic svg { display: block; }
.w-scrim { position: absolute; left: 0; right: 0; top: 0; background: linear-gradient(@BG@ 0%, @BG@ 72%, rgba(38,38,36,0) 100%); }
.w-chip { position: absolute; left: 10px; top: 10px; width: 42px; height: 42px; border-radius: 50%; background: #31312F;
  display: flex; align-items: center; justify-content: center; color: @FG@; }
.w-pill { position: absolute; left: 60px; display: flex; align-items: center; gap: 10px; padding: 11px 16px; border-radius: 18px;
  background: #31312F; font-size: 15px; font-weight: 800; line-height: 17.6px; letter-spacing: 0; color: rgba(232,228,216,0.92); white-space: nowrap; }
.w-content { position: absolute; left: 16px; right: 16px; }
.w-ring { position: absolute; inset: 0; border-radius: 16px; box-shadow: inset 0 0 0 2px @ACC@; opacity: 0; }
.w-caret { display: inline-block; width: 2px; height: 1.15em; background: @ACC@; vertical-align: -0.2em; margin-left: 0; }
.w-btn { display: flex; align-items: center; justify-content: center; gap: 8px; border-radius: 999px; font-size: 14px; font-weight: 600;
  letter-spacing: 0.1px; white-space: nowrap; }
.w-sec { padding: 16px 6px 8px; font-size: 16px; font-weight: 700; line-height: 24px; letter-spacing: 0.1px; color: @ACC@; }
.w-info { display: flex; align-items: flex-start; gap: 12px; padding: 14px 16px; border-radius: 26px; background: #2E2E2C;
  font-size: 12px; line-height: 16.8px; letter-spacing: 0.2px; color: rgba(232,228,216,0.86); }
.w-info .w-ic { color: rgba(232,228,216,0.86); }
.w-mf { position: relative; margin-top: 12px; min-height: 158px; background: #2E2E2C; border-radius: 16px; padding: 16px 20px;
  box-shadow: inset 0 0 0 1px rgba(232,228,216,0.26); font-family: 'ChukMono', monospace; font-size: 14px; line-height: 21px;
  letter-spacing: 0.3px; color: @FG@; white-space: pre-wrap; font-variant-ligatures: contextual; }
.w-full { position: absolute; top: 6px; right: 6px; width: 32px; height: 32px; border-radius: 50%; background: #41413E;
  display: flex; align-items: center; justify-content: center; }
.w-mrow { display: flex; align-items: center; margin-top: 12px; }
.w-out { height: 48px; padding: 0 18px; box-shadow: inset 0 0 0 1px rgba(232,228,216,0.576); color: @FG@; }
.w-count { margin-left: 12px; font-size: 12px; line-height: 16.8px; letter-spacing: 0.4px; color: rgba(232,228,216,0.86); white-space: nowrap; }
.w-msave { margin-top: 24px; height: 52px; font-size: 15px; background: rgba(232,228,216,0.12); color: rgba(232,228,216,0.38); }
/* ---------- the workspace chip in the composer (workspace_selection_dropdown.dart) */
.a-ws { height: 36px; padding: 0 8px; border-radius: 18px; background: #14B8A6; box-shadow: inset 0 0 0 2px rgba(20,184,166,0.8);
  display: inline-flex; align-items: center; color: #FFFFFF; font-size: 13px; font-weight: 400; line-height: 1; white-space: nowrap; }
.a-ws .w-ic { color: #FFFFFF; }
.a-ws-n { margin-left: 6px; max-width: 80px; overflow: hidden; text-overflow: ellipsis; }
.a-ws-d { margin-left: 2px; color: rgba(255,255,255,0.7); display: inline-flex; }
/* ---------- server side: row editor panel (9:16) */
.rp-f { padding: 22px 32px 0; }
.rp-l { display: flex; align-items: baseline; gap: 14px; font-size: 34px; line-height: 44px; color: #11181C; white-space: nowrap; }
.rp-l b { font-weight: 600; }
.rp-l span { color: #889096; }
.rp-v { margin-top: 10px; padding: 12px 18px; border: 1px solid #DFE3E8; border-radius: 10px; background: #F8F9FA; font-family: 'ChukMono', monospace;
  font-size: 34px; line-height: 48px; color: #11181C; font-variant-ligatures: none; white-space: pre-wrap; word-break: break-all; }
.rp-last { padding-bottom: 28px; }
/* ---------- hook paper: plain box, thermal receipts, sticky note */
.pp { position: absolute; }
.box-back { position: absolute; background: #B99873; border-radius: 6px 6px 2px 2px; }
.box-front { position: absolute; background: linear-gradient(180deg, #CDAE86 0%, #C4A37A 100%); border-radius: 3px 3px 8px 8px;
  box-shadow: 0 26px 50px -24px rgba(0,0,0,0.45), inset 0 3px 0 rgba(255,255,255,0.18); }
.box-lid { position: absolute; background: linear-gradient(180deg, #D3B68F 0%, #C9A97F 100%); border-radius: 5px;
  box-shadow: 0 20px 40px -22px rgba(0,0,0,0.4); }
.box-slot { position: absolute; left: 50%; width: 22%; height: 9%; top: 34%; transform: translateX(-50%); border-radius: 40px; background: rgba(42,31,23,0.18); }
.rc { position: absolute; background: #FBF8F2; box-shadow: 0 18px 36px -20px rgba(0,0,0,0.38), 0 0 0 1px rgba(42,31,23,0.06);
  font-family: 'ChukMono', monospace; color: @INK@; font-variant-ligatures: none; }
.rc-row { position: absolute; left: 0; right: 0; display: flex; justify-content: space-between; white-space: nowrap; }
.rc-c { justify-content: center; }
.rc-dash { position: absolute; height: 0; border-top: 3px dashed rgba(42,31,23,0.35); }
.rc-soft { color: @SOFT@; }
.pp-sticky { position: absolute; background: #E8D4B0; border-radius: 3px; box-shadow: 0 22px 44px -22px rgba(0,0,0,0.38); }
.pp-t { position: absolute; font-family: 'Newsreader', serif; font-weight: 600; color: @INK@; white-space: nowrap; letter-spacing: -0.005em; }
"""


def header(title):
    """FloatingAppBar without tabs and without a leading pill icon."""
    return ('<div class="w-scrim" style="height:62px"></div>'
            f'<div class="w-chip">{ic("arrow-left02", 22)}</div>'
            f'<div class="w-pill" style="top:{31 - 39.6 / 2:.1f}px"><span>{esc(title)}</span></div>')


def memory_page(pid, width, height, scroll, hint_text, old, new):
    """system_prompt_page.dart, the Memory section. Ids: {pid}-mf (field), -ring, -typed,
    -caret, -cnt{n} (one span per character count), -save."""
    counts = "".join(f'<span id="{pid}-cnt{n}" style="display:{"inline" if n == len(old) else "none"}">{n} characters</span>'
                     for n in range(len(old), len(old) + len(new) + 1))
    content = f"""
<div class="w-content" data-layout-allow-overlap id="{pid}-c" style="top:{70 - scroll}px">
  <div class="w-sec">Memory</div>
  <div class="w-info">{ic('information-circle', 18)}<span>{esc(hint_text)}</span></div>
  <div class="w-mf" id="{pid}-mf"><span class="w-ring" id="{pid}-ring"></span><span>{esc(old)}</span><span id="{pid}-typed"></span><span class="w-caret" id="{pid}-caret" style="opacity:0"></span><span class="w-full">{ic('m-open-in-full-rounded', 16, 'rgba(232,228,216,0.86)')}</span></div>
  <div class="w-mrow"><span class="w-btn w-out">{ic('m-download-outlined', 18)}<span>Import from another AI</span></span><span class="w-count">{counts}</span></div>
  <div class="w-btn w-msave" id="{pid}-save">{ic('tick02', 20)}<span>Save changes</span></div>
</div>"""
    return (f'<div class="w-page" id="{pid}" style="width:{width}px;height:{height}px">{content}'
            f'{header("AI Identity & Memory")}</div>')


def ws_chip(id_, name):
    """WorkspaceSelectionDropdown, a workspace selected."""
    return (f'<span class="a-ws" id="{id_}">{ic("m-work-outline", 18, "#FFFFFF")}<span class="a-ws-n">{esc(name)}</span>'
            f'<span class="a-ws-d">{ic("arrow-down01", 16, "rgba(255,255,255,0.7)")}</span></span>')


def with_ws(composer_html, chip_html):
    """chukvid.ui.composer() with the workspace chip after the + button (gap 8 = .a-row gap)."""
    marker = '<span class="a-grow"></span>'
    assert composer_html.count(marker) == 1
    return composer_html.replace(marker, chip_html + marker)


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


# ------------------------------------------------------------------ hook paper
def receipt(id_, x, y, w, rows, size, rot=0.0, z=1):
    """Thermal receipt. rows: list of ("c", text) centred, ("lr", left, right), ("dash",),
    ("gap",). Height follows the rows; the bottom edge is torn (zigzag clip-path)."""
    lh = round(size * 1.45)
    pad = round(size * 1.1)
    y0 = pad
    parts = []
    for r in rows:
        if r[0] == "gap":
            y0 += lh * 0.5
            continue
        if r[0] == "dash":
            parts.append(f'<div class="rc-dash" style="left:{pad}px;right:{pad}px;top:{y0 + lh * 0.45:.0f}px"></div>')
            y0 += lh
            continue
        if r[0] == "c":
            parts.append(f'<div class="rc-row rc-c" style="top:{y0:.0f}px;font-size:{size}px;line-height:{lh}px">{esc(r[1])}</div>')
        else:
            soft = ' class="rc-soft"' if len(r) > 3 and r[3] else ""
            parts.append(f'<div class="rc-row" style="top:{y0:.0f}px;padding:0 {pad}px;font-size:{size}px;line-height:{lh}px">'
                         f'<span{soft}>{esc(r[1])}</span><span>{esc(r[2])}</span></div>')
        y0 += lh
    h = y0 + pad * 1.4
    teeth = 14
    pts = ["0 0", "100% 0"]
    for k in range(teeth, -1, -1):
        xx = k * 100 / teeth
        yy = "100%" if k % 2 == 0 else f"calc(100% - {size * 0.5:.0f}px)"
        pts.append(f"{xx:.2f}% {yy}")
    clip = "polygon(" + ",".join(pts) + ")"
    return (f'<div class="rc" id="{id_}" style="left:{x}px;top:{y}px;width:{w}px;height:{h:.0f}px;transform:rotate({rot}deg);'
            f'clip-path:{clip};z-index:{z}">{"".join(parts)}</div>'), h


def shoebox(id_, x, y, w, h, inside=""):
    """Plain open cardboard box: back wall, the receipts inside (between the walls), front wall
    with a hand slot, the lid leaning against the back. No print, no brand."""
    back_h = h * 0.92
    return (f'<div class="pp" id="{id_}" style="left:{x}px;top:{y}px;width:{w}px;height:{h}px">'
            f'<div class="box-lid" id="{id_}-lid" style="left:{w * 0.08:.0f}px;top:{-h * 0.62:.0f}px;width:{w * 0.84:.0f}px;height:{h * 0.62:.0f}px;transform:rotate(-7deg)"></div>'
            f'<div class="box-back" style="left:{w * 0.03:.0f}px;top:{h - back_h - h * 0.06:.0f}px;width:{w * 0.94:.0f}px;height:{back_h:.0f}px"></div>'
            f'<div class="fill" style="overflow:visible">{inside}</div>'
            f'<div class="box-front" style="left:0;top:{h * 0.22:.0f}px;width:{w}px;height:{h * 0.78:.0f}px"><div class="box-slot"></div></div>'
            f'</div>')


def sticky(id_, x, y, w, lines, size, rot=0.0):
    lh = round(size * 1.18)
    top = (w - len(lines) * lh) / 2
    rows = "".join(f'<div class="pp-t" style="left:0;right:0;text-align:center;top:{top + i * lh:.0f}px;font-size:{size}px;line-height:{lh}px">{esc(t)}</div>'
                   for i, t in enumerate(lines))
    return (f'<div class="pp-sticky" id="{id_}" style="left:{x}px;top:{y}px;width:{w}px;height:{w}px;transform:rotate({rot}deg)">'
            f'{rows}</div>')
