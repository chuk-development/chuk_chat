"""Render deterministic canvas frames and remux the reference AAC without encoding."""

import base64
import os
import subprocess
import sys
import shutil
from pathlib import Path
from playwright.sync_api import sync_playwright

os.chdir(Path(__file__).resolve().parent)
out = Path("capture")
out.mkdir(exist_ok=True)
for asset in [
    "../_lib/assets/js/gsap.min.js",
    "../../../assets/fonts/Inter-wght.ttf",
    "../../../assets/logo.svg",
    "../../../assets/wordmark.svg",
]:
    shutil.copy(asset, out)
for group, files in {
    "model_logos": ["zai", "deepseek", "moonshot", "minimax", "qwen", "openai"],
    "icons/hugeicons": ["square-lock02"],
}.items():
    for name in files:
        svg = (Path("../../../assets") / group / (name + ".svg")).read_text()
        (out / (name + ".svg")).write_text(svg.replace("currentColor", "#e4e6e7"))
with sync_playwright() as pw:
    browser = pw.chromium.launch(args=["--allow-file-access-from-files"])
    for name, w, h in [("home", 1440, 810), ("chat", 1440, 810), ("picker", 328, 418)]:
        page = browser.new_page(
            viewport={"width": w, "height": h}, device_scale_factor=2
        )
        page.goto(Path(name + ".html").resolve().as_uri())
        page.evaluate("document.fonts.ready")
        if name == "home":
            page.add_style_tag(
                content="#draft:before,#draft:after{display:none!important}"
            )
            page.evaluate(
                "document.getElementById('heading').hidden=true;document.getElementById('draft').textContent=''"
            )
        for i in [0] if name != "picker" else [1, 2, 3, 4, 5, 6]:
            if i:
                page.evaluate("i=>setPicker(true,i)", i)
            page.screenshot(path=out / f"{name}{i}.png", omit_background=True)
        if name == "home":
            page.evaluate(
                "document.getElementById('modeLabel').textContent='DeepSeek V4.1 Flash'"
            )
            page.screenshot(path=out / "home1.png")
        page.close()
    page = browser.new_page(viewport={"width": 1920, "height": 1080})
    page.on("pageerror", lambda e: print(e, flush=True))
    page.goto(Path("index.html").resolve().as_uri())
    page.evaluate("window.ready")

    def frame(n):
        return base64.b64decode(
            page.evaluate(
                """n=>{
          window.draw(n/30);
          return document.querySelector('canvas').toDataURL('image/jpeg',.965).split(',')[1]
        }""",
                n,
            )
        )

    if len(sys.argv) > 1:
        for n in sys.argv[1:]:
            (out / f"{n}.jpg").write_bytes(frame(int(n)))
    else:
        Path("renders").mkdir(exist_ok=True)
        cmd = "ffmpeg -v error -y -f image2pipe -framerate 30 -vcodec mjpeg -i - -i mix.m4a -map 0:v -map 1:a -vf scale=in_range=full:out_range=tv:out_color_matrix=bt709,format=yuv420p -colorspace bt709 -color_trc bt709 -color_primaries bt709 -c:v libx264 -threads 6 -preset fast -crf 15 -c:a copy -movflags +faststart renders/Chuk-Chat.mp4"
        with subprocess.Popen(cmd.split(), stdin=subprocess.PIPE) as p:
            for n in range(1210):
                data = frame(n)
                (out / f"frame-{n:04}.jpg").write_bytes(data)
                p.stdin.write(data)
                if n % 100 == 0:
                    print(n, flush=True)
            p.stdin.close()
            if p.wait():
                sys.exit(1)
    browser.close()
