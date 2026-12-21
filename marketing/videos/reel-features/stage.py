"""Stage the product artwork and the directly rendered frame sequences."""

import os
import shutil
import sys
import subprocess as sp
from pathlib import Path
from playwright.sync_api import sync_playwright
from PIL import Image
import numpy as np

os.chdir(Path(__file__).resolve().parent)
root = Path("../../..").resolve()
build = root / "_scratch/features"
media = Path("media")
media.mkdir(exist_ok=True)
sp.run([sys.executable, "../../films/sixty/artwork.py", str(media)], check=True)
for path in ("../_lib/assets/js/gsap.min.js", "../../../assets/fonts/Inter-wght.ttf"):
    shutil.copy(path, media)
for group, names in [
    ("model_logos", "deepseek qwen mistral openai moonshot zai meta google minimax"),
    (
        "icons/hugeicons",
        "mic01 call-end01 volume-high cancel01 check tick-double02 security-check square-lock02 sent search01 mail01 attachment01 globe02",
    ),
]:
    for name in names.split():
        svg = (
            (root / "assets" / group / (name + ".svg"))
            .read_text()
            .replace("currentColor", "#f5f6fb")
        )
        svg = svg.replace(
            "#1A1A1A", {"qwen": "#afa4ff", "minimax": "#ff829c"}.get(name, "#f5f6fb")
        )
        (media / (name + ".svg")).write_text(svg)
for name in ["logo", "wordmark"]:
    mask = Image.open(media / (name + ".png")).convert("L")
    img = Image.new("RGBA", mask.size, (250, 250, 255))
    img.putalpha(mask)
    img.save(media / (name + ".png"))
rng = np.random.default_rng(16)
a = np.full((640, 640, 4), 255, dtype=np.uint8)
a[:, :, :3] = rng.integers(0, 256, (640, 640, 1))
Image.fromarray(a).save(media / "grain.png")
for name in ["laptop", "letter", "binoculars", "cheer", "lock"]:
    path = build / name if name == "lock" else build / "avatars" / name
    if path.exists() and not (media / name).exists():
        (media / name).symlink_to(
            os.path.relpath(path, media), target_is_directory=True
        )
if "sync" in sys.argv:
    (media / "sync").mkdir(exist_ok=True)
    with sync_playwright() as pw:
        browser = pw.chromium.launch(args=["--allow-file-access-from-files"])
        page = browser.new_page(viewport={"width": 1920, "height": 1080})
        page.goto(Path("sync.html").resolve().as_uri())
        page.evaluate("document.fonts.ready")
        for n in reversed(range(165)) if "reverse" in sys.argv else range(165):
            if (media / "sync" / f"{n:03}.png").exists() and "resume" in sys.argv:
                continue
            page.evaluate("n=>window.seek(n/30)", n)
            page.screenshot(path=media / "sync" / f"{n:03}.png", omit_background=True)
            if n % 30 == 0:
                print(n, flush=True)
        browser.close()
