"""Render the storyboard stills: python3 board.py [name ...]"""

import sys
from pathlib import Path
from playwright.sync_api import sync_playwright

here = Path(__file__).resolve().parent
out = here.parents[2] / "_scratch/ask/ansehen"
SHOTS = "empty boss cipher q1 q2 q3 models sidekicks email sync deal end".split()
out.mkdir(parents=True, exist_ok=True)
with sync_playwright() as p:
    b = p.chromium.launch(args=["--allow-file-access-from-files"])
    page = b.new_page(viewport={"width": 1920, "height": 1080})
    page.on("pageerror", lambda e: print(e))
    for name in sys.argv[1:] or SHOTS:
        page.goto(f"{(here / 'board.html').as_uri()}?k={name}")
        page.evaluate("window.ready")
        page.screenshot(path=out / f"{SHOTS.index(name) + 1:02}_{name}.png")
    b.close()
