"""The bare CC mark and the first line of the wordmark, trimmed to their ink.

assets/wordmark.svg carries a second line with another slogan (scale .004883).
Only the eight paths of "Chuk Chat" (scale .010742) are taken. Nothing in
assets is changed.
"""
import re
import subprocess as sp
from pathlib import Path

repo = Path(__file__).resolve().parents[3]
out = repo / "_scratch/time/work/brand"
out.mkdir(parents=True, exist_ok=True)
paths = re.findall(r'<path transform="translate\([^"]*scale\(0\.010742,-0\.010742\)" d="[^"]*"/>', (repo / "assets/wordmark.svg").read_text())
assert len(paths) == 8
(out / "name.svg").write_text('<svg xmlns="http://www.w3.org/2000/svg" viewBox="-2 0 140 22" width="1400" height="220">' + "".join(paths) + "</svg>")
for src, name, w in ((out / "name.svg", "name", 2800), (repo / "assets/logo.svg", "mark", 1400)):
    sp.run(["inkscape", str(src), "-w", str(w), "-o", str(out / f"{name}.png")], check=True, capture_output=True)
    sp.run(["convert", str(out / f"{name}.png"), "-trim", "+repage", str(out / f"{name}.png")], check=True)
