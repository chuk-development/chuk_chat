"""Episode 20 only: the paper of the hook, and two app pieces copied from episode 12.

Paper (no app UI, no brand): a paper napkin with an ink sketch (phone with a map pin, a paw,
a price, a crossed-out line) and a sticky note. Off-white / tan paper on the 08 canvas,
ink in Newsreader, neutral black shadow only. Sketch strokes are SVG, drawn on with
stroke-dashoffset.

App pieces, copied (not imported) from chuk-12-memory/_work/ui12.py, rebuilt 1:1 there from
workspace_detail_page.dart (Settings tab) and the Supabase row editor panel, with fidelity
sheets in chuk-12-memory/_work/fidelity/. Only the workspace colour differs:
Workspace("Side project").displayColor = kWorkspaceColors[11] = #64748B (Slate),
displayIcon = kWorkspaceIcons[13] = rocket_launch_outlined (`dart run _work/ws_hash.dart`).
"""
import json
from pathlib import Path

from chukvid.core import esc

HERE = Path(__file__).resolve().parent
_ICONS = json.loads((HERE / "gen/icons.json").read_text())

WS = "#64748B"                    # kWorkspaceColors[11]
WS_DOWN = "#566476"               # pressed overlay on the FilledButton


def ic(name, size, color="currentColor", style=""):
    """AppIcon: HugeIcons draw at 0.86 of the box (huge_icon.dart _opticalInset); a Material
    fallback glyph fills its box like Icon."""
    d = _ICONS[name]
    px = size * (0.86 if d["kind"] == "huge" else 1.0)
    return (f'<span class="w-ic" style="width:{size}px;height:{size}px;color:{color};{style}">'
            f'<svg viewBox="{d["viewBox"]}" fill="none" style="width:{px:.2f}px;height:{px:.2f}px">'
            f'{d["inner"]}</svg></span>')


PAPER_CSS = """
.pp { position: absolute; background: #FBF8F2; border-radius: 6px; box-shadow: 0 22px 44px -22px rgba(0,0,0,0.38), 0 0 0 1px rgba(42,31,23,0.06); }
.pp-nap { border-radius: 4px; background:
  linear-gradient(90deg, transparent 49.6%, rgba(42,31,23,0.07) 50%, rgba(255,255,255,0.5) 50.4%, transparent 51%),
  linear-gradient(180deg, transparent 49.6%, rgba(42,31,23,0.07) 50%, rgba(255,255,255,0.5) 50.4%, transparent 51%),
  #FBF8F2; }
.pp-nap::before { content: ''; position: absolute; inset: 18px; border: 3px dotted rgba(42,31,23,0.13); border-radius: 2px; }
.pp-nap svg { position: absolute; inset: 0; width: 100%; height: 100%; overflow: visible; }
.nk-t { font-family: 'Newsreader', serif; font-weight: 600; fill: @INK@; }
.nk-soft { fill: @SOFT@; }
.nk-d, .nk-x { fill: none; stroke: @INK@; stroke-linecap: round; stroke-linejoin: round; }
.pp-sticky { background: #E8D4B0; border-radius: 3px; }
.pp-t { position: absolute; font-family: 'Newsreader', serif; font-weight: 600; color: @INK@; white-space: nowrap; letter-spacing: -0.005em; }
"""


def napkin(id_, x, y, size, rot=0.0):
    """Square paper napkin (fold creases, embossed dotted edge) with the sketch, in a 760 box.
    Sketch strokes: class nk-d (nk-dr = drawn on in the film), {id_}-x0 the strike over "tell Tom?"."""
    s = f"""<svg viewBox="0 0 760 760">
  <text class="nk-t" x="66" y="124" font-size="57">dog walks, on demand?</text>
  <rect class="nk-d" x="86" y="196" width="214" height="388" rx="34" stroke-width="6"/>
  <path class="nk-d" d="M160 226 H226" stroke-width="6"/>
  <path class="nk-d" d="M193 392 C171 360 156 344 156 318 A37 37 0 1 1 230 318 C230 344 215 360 193 392 Z" stroke-width="6"/>
  <circle class="nk-d" cx="193" cy="317" r="12" stroke-width="5"/>
  <path class="nk-d nk-dr" d="M128 540 C150 490 214 520 226 470 C234 436 196 430 193 404" stroke-width="5"/>
  <ellipse class="nk-d nk-dr" cx="522" cy="318" rx="58" ry="46" stroke-width="6"/>
  <ellipse class="nk-d nk-dr" cx="452" cy="252" rx="18" ry="25" transform="rotate(-24 452 252)" stroke-width="5"/>
  <ellipse class="nk-d nk-dr" cx="499" cy="222" rx="18" ry="26" transform="rotate(-8 499 222)" stroke-width="5"/>
  <ellipse class="nk-d nk-dr" cx="550" cy="222" rx="18" ry="26" transform="rotate(8 550 222)" stroke-width="5"/>
  <ellipse class="nk-d nk-dr" cx="596" cy="252" rx="18" ry="25" transform="rotate(24 596 252)" stroke-width="5"/>
  <path class="nk-d nk-dr" d="M520 384 C526 420 512 446 486 466 M486 466 L512 462 M486 466 L490 440" stroke-width="5"/>
  <text class="nk-t" x="384" y="540" font-size="60">€12 / walk</text>
  <text class="nk-t nk-soft" x="384" y="660" font-size="54">tell Tom?</text>
  <path class="nk-x" id="{id_}-x0" d="M372 642 C 450 628, 540 650, 620 634" stroke-width="5"/>
  <path class="nk-x" id="{id_}-x1" d="M378 656 C 460 644, 548 664, 616 650" stroke-width="4"/>
</svg>"""
    return (f'<div class="pp pp-nap" id="{id_}" style="left:{x}px;top:{y}px;width:{size}px;height:{size}px;'
            f'transform:rotate({rot}deg)">{s}</div>')


def sticky(id_, x, y, w, lines, size, rot=0.0):
    """Square sticky note, lines centred."""
    lh = round(size * 1.18)
    top = (w - len(lines) * lh) / 2
    rows = "".join(f'<div class="pp-t" style="left:0;right:0;text-align:center;top:{top + i * lh:.0f}px;font-size:{size}px;line-height:{lh}px">{esc(t)}</div>'
                   for i, t in enumerate(lines))
    return (f'<div class="pp pp-sticky" id="{id_}" style="left:{x}px;top:{y}px;width:{w}px;height:{w}px;transform:rotate({rot}deg)">'
            f'{rows}</div>')


def draw_js(sel, t, dur=0.45, stagger=0.18):
    """Draw SVG strokes on: stroke-dasharray from their length (measured in the page)."""
    return (f"document.querySelectorAll('{sel}').forEach(function (p) {{ var L = p.getTotalLength() + 2; "
            f"p.style.strokeDasharray = L; p.style.strokeDashoffset = L; }});\n"
            f"  tl.to('{sel}', {{ strokeDashoffset: 0, duration: {dur}, stagger: {stagger}, ease: 'power2.inOut' }}, {t:.2f});")


# ------------------------------------------------------------------ app pieces (from episode 12)
APP_CSS = """
@font-face { font-family: 'ChukEmoji'; src: url('assets/fonts/lock-emoji.ttf') format('truetype'); }
.w-page { position: absolute; left: 0; top: 0; overflow: hidden; background: @BG@; color: @FG@; font-family: 'Ubuntu', sans-serif;
  font-size: 14px; line-height: 1.4; letter-spacing: 0.3px; }
.w-ic { display: inline-flex; align-items: center; justify-content: center; flex: none; }
.w-ic svg { display: block; }
.w-scrim { position: absolute; left: 0; right: 0; top: 0; background: linear-gradient(@BG@ 0%, @BG@ 72%, rgba(38,38,36,0) 100%); }
.w-chip { position: absolute; left: 10px; top: 10px; width: 42px; height: 42px; border-radius: 50%; background: #31312F;
  display: flex; align-items: center; justify-content: center; color: @FG@; }
.w-pill { position: absolute; left: 60px; display: flex; align-items: center; gap: 10px; padding: 11px 16px; border-radius: 18px;
  background: #31312F; font-size: 15px; font-weight: 800; line-height: 17.6px; letter-spacing: 0; color: rgba(232,228,216,0.92); white-space: nowrap; }
.w-pico { width: 30px; height: 30px; border-radius: 8px; background: rgba(100,116,139,0.2); display: flex; align-items: center; justify-content: center; }
.w-tabs { position: absolute; left: 0; right: 0; top: 62px; height: 48px; display: flex; }
.w-tab { position: relative; flex: 1; display: flex; align-items: center; justify-content: center; }
.w-tabl { position: relative; display: flex; align-items: center; height: 46px; font-size: 14px; font-weight: 500; letter-spacing: 0.1px;
  color: rgba(232,228,216,0.86); white-space: nowrap; }
.w-tabl .w-ic { margin-right: 6px; color: @FG@; }
.w-tab.on .w-tabl, .w-tab.on .w-tabl .w-ic { color: #64748B; }
.w-badge { margin-left: 6px; padding: 1px 6px; border-radius: 10px; background: rgba(100,116,139,0.15); color: #64748B; font-size: 11px;
  font-weight: 600; line-height: 1.4; letter-spacing: 0; }
.w-ind { position: absolute; left: 0; right: 0; bottom: -1px; height: 3px; border-radius: 3px 3px 0 0; background: #64748B; }
.w-div { position: absolute; left: 0; right: 0; top: 109px; height: 1px; background: rgba(232,228,216,0.26); }
.w-content { position: absolute; left: 16px; right: 16px; }
.w-card { position: relative; background: #363634; border-radius: 16px; padding: 20px; }
.w-card + .w-card { margin-top: 16px; }
.w-row { display: flex; align-items: center; }
.w-av { width: 48px; height: 48px; border-radius: 14px; background: rgba(100,116,139,0.2); display: flex; align-items: center; justify-content: center; margin-right: 16px; }
.w-stat { font-size: 14px; font-weight: 500; line-height: 19.6px; color: @FG@; }
.w-upd { margin-top: 2px; font-size: 12px; line-height: 16.8px; letter-spacing: 0.1px; color: rgba(232,228,216,0.5); }
.w-lbl { font-size: 13px; font-weight: 600; line-height: 19px; color: rgba(232,228,216,0.7); }
.w-f { position: relative; background: #2E2E2C; border-radius: 16px; padding: 16px 20px; font-size: 16px; line-height: 24px; letter-spacing: 0.5px;
  color: @FG@; white-space: pre-wrap; word-break: normal; }
.w-ring { position: absolute; inset: 0; border-radius: 16px; box-shadow: inset 0 0 0 2px @ACC@; opacity: 0; }
.w-hint { color: rgba(232,228,216,0.861); font-size: 15px; letter-spacing: 0.3px; }
.w-caret { display: inline-block; width: 2px; height: 1.15em; background: @ACC@; vertical-align: -0.2em; margin-left: 0; }
.w-caret.abs { position: absolute; left: 20px; top: 18px; height: 20px; }
.w-ctitle { font-size: 15px; font-weight: 600; line-height: 21px; letter-spacing: 0.1px; color: @FG@; }
.w-csub { margin-top: 4px; font-size: 12px; line-height: 16.8px; letter-spacing: 0.1px; color: rgba(232,228,216,0.5); }
.w-btn { display: flex; align-items: center; justify-content: center; gap: 8px; border-radius: 999px; font-size: 14px; font-weight: 600;
  letter-spacing: 0.1px; white-space: nowrap; }
.w-save { margin-top: 16px; height: 48px; background: #64748B; color: #FFFFFF; }
/* server side: row editor panel (9:16) */
.rp-f { padding: 22px 32px 0; }
.rp-l { display: flex; align-items: baseline; gap: 14px; font-size: 34px; line-height: 44px; color: #11181C; white-space: nowrap; }
.rp-l b { font-weight: 600; }
.rp-l span { color: #889096; }
.rp-v { margin-top: 10px; padding: 12px 18px; border: 1px solid #DFE3E8; border-radius: 10px; background: #F8F9FA; font-family: 'ChukMono', 'ChukEmoji', monospace;
  font-size: 34px; line-height: 48px; color: #11181C; font-variant-ligatures: none; white-space: pre-wrap; word-break: break-all; }
.rp-last { padding-bottom: 28px; }
.emo { font-family: 'ChukEmoji'; font-style: normal; }
.nul { color: #889096; }
"""

CSS = PAPER_CSS + APP_CSS


def header(title, icon=None, tabs=None, sel=None):
    """FloatingAppBar (+ TabBar). tabs: [(icon, label, badge or None)]."""
    h = 110 if tabs else 62
    pico = f'<span class="w-pico">{ic(icon, 16, WS)}</span>' if icon else ""
    pill_h = 52 if icon else 39.6
    out = [f'<div class="w-scrim" style="height:{h}px"></div>',
           f'<div class="w-chip">{ic("arrow-left02", 22)}</div>',
           f'<div class="w-pill" style="top:{31 - pill_h / 2:.1f}px">{pico}<span>{esc(title)}</span></div>']
    if tabs:
        ts = []
        for i, (tic, lab, badge) in enumerate(tabs):
            on = " on" if i == sel else ""
            b = f'<span class="w-badge">{badge}</span>' if badge else ""
            ind = '<span class="w-ind"></span>' if i == sel else ""
            ts.append(f'<div class="w-tab{on}"><div class="w-tabl">{ic(tic, 18)}<span>{esc(lab)}</span>{b}{ind}</div></div>')
        out.append(f'<div class="w-div"></div><div class="w-tabs">{"".join(ts)}</div>')
    return "".join(out)


def workspace_page(pid, width, height, scroll, name, desc, chats, files, updated, hint):
    """workspace_detail_page.dart, Settings tab. Ids: {pid}-pf (prompt field), -ph (hint),
    -typed, -caret, -save (Save Changes, hidden until a change)."""
    content = f"""
<div class="w-content" data-layout-allow-overlap id="{pid}-c" style="top:{78 - scroll}px">
  <div class="w-card">
    <div class="w-row"><span class="w-av">{ic('m-rocket-launch-outlined', 24, WS)}</span>
      <div><div class="w-stat">{chats} chats, {files} files</div><div class="w-upd">Updated {esc(updated)}</div></div></div>
    <div class="w-lbl" style="margin-top:20px">Workspace Name</div>
    <div class="w-f" style="margin-top:8px;height:56px">{esc(name)}</div>
    <div class="w-lbl" style="margin-top:16px">Description</div>
    <div class="w-f" style="margin-top:8px;height:104px">{esc(desc)}</div>
  </div>
  <div class="w-card">
    <div class="w-row">{ic('settings02', 20, WS, 'margin-right:8px')}<span class="w-ctitle">Custom System Prompt</span></div>
    <div class="w-csub">These instructions are sent to the AI at the start of every chat in this workspace.</div>
    <div class="w-f" id="{pid}-pf" style="margin-top:12px;height:176px"><span class="w-ring" id="{pid}-ring"></span><span class="w-caret abs" id="{pid}-caret0" style="opacity:0"></span><span class="w-hint" id="{pid}-ph">{esc(hint)}</span><span id="{pid}-typed" style="display:none"></span><span class="w-caret" id="{pid}-caret" style="opacity:0"></span></div>
  </div>
  <div class="w-btn w-save" id="{pid}-save" style="opacity:0">{ic('m-save', 18)}<span>Save Changes</span></div>
</div>"""
    tabs = [("file01", "Files", files), ("message01", "Chats", chats), ("settings01", "Settings", None)]
    return (f'<div class="w-page" id="{pid}" style="width:{width}px;height:{height}px">{content}'
            f'{header(name, "m-rocket-launch-outlined", tabs, 2)}</div>')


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
