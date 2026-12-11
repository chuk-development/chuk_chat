"""Episode 18 pieces: the paper mess of the hook (generic, unbranded bills + a red stamp).

These are not app UI: plain paper on the canvas, like the notes and drafts of the series
pattern (SERIES-PRIVACY.md, Wave 2, s01). No logo, no brand, no real person, no real
account number. Amounts are the ones the prompt names.
"""
from chukvid.core import esc

STAMP_RED = "#A8362B"     # muted ink red, flat (no glow, no coloured shadow)

CSS = """
.bill { position: absolute; background: #FCFAF5; border-radius: 6px; overflow: hidden;
  box-shadow: 0 2px 0 rgba(0,0,0,0.04), 0 22px 44px -22px rgba(0,0,0,0.38);
  font-family: 'Ubuntu', sans-serif; color: @INK@; }
.bill-top { display: flex; align-items: center; gap: 0.6em; padding: 0.9em 1.1em 0.7em; border-bottom: 2px solid #E3D9CA; }
.bill-mk { width: 1.3em; height: 1.3em; border-radius: 0.3em; background: #CDBFAA; flex: none; }
.bill-t { font-weight: 700; white-space: nowrap; }
.bill-b { padding: 0.8em 1.1em 1em; }
.bill-r { display: flex; justify-content: space-between; gap: 1em; color: @SOFT@; white-space: nowrap; line-height: 1.7; }
.bill-r b { color: @INK@; font-weight: 600; }
.bill-due { margin-top: 0.6em; padding-top: 0.6em; border-top: 1px dashed #D6CAB8; display: flex; justify-content: space-between; align-items: baseline; white-space: nowrap; }
.bill-due span { color: @SOFT@; }
.bill-due b { font-family: 'ChukMono', monospace; font-size: 1.6em; font-weight: 700; color: @INK@; }
.bill-ln { height: 0.42em; margin-top: 0.7em; border-radius: 0.21em; background: #ECE4D7; }
.stamp { position: absolute; padding: 0.12em 0.45em; border: 0.11em solid STAMP; border-radius: 0.14em;
  color: STAMP; font-family: 'Ubuntu', sans-serif; font-weight: 800; letter-spacing: 0.08em; white-space: nowrap;
  mix-blend-mode: multiply; opacity: 0.9; }
""".replace("STAMP", STAMP_RED)

BILLS = [
    # id, title, rows, due label, amount
    ("card", "Card statement", [("Account", "···· 4417"), ("Statement date", "01 Dec 2026")], "Balance due", "2,400.00"),
    ("car", "Car loan", [("Contract", "··· 0932"), ("Instalment", "15 Nov 2026")], "Balance", "6,100.00"),
    ("phone", "Mobile plan", [("Customer", "··· 7781"), ("Invoice date", "28 Nov 2026")], "Amount due", "380.00"),
]


def bill(id_, title, rows, due_label, amount, font, width):
    rs = "".join(f'<div class="bill-r"><span>{esc(k)}</span><b>{esc(v)}</b></div>' for k, v in rows)
    return (f'<div class="bill" id="{id_}" style="font-size:{font}px;width:{width}px">'
            f'<div class="bill-top"><span class="bill-mk"></span><span class="bill-t">{esc(title)}</span></div>'
            f'<div class="bill-b">{rs}<div class="bill-due"><span>{esc(due_label)}</span><b>{esc(amount)}</b></div>'
            f'<div class="bill-ln" style="width:92%"></div><div class="bill-ln" style="width:70%"></div>'
            f'<div class="bill-ln" style="width:81%"></div></div></div>')


def stamp(id_, text, font):
    return f'<div class="stamp" id="{id_}" data-layout-allow-overlap style="font-size:{font}px">{esc(text)}</div>'
