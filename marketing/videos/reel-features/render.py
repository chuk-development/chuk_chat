"""Render selected preview frames, or the complete 30 fps film."""

import base64
import os
from pathlib import Path
import subprocess as sp
import sys
from playwright.sync_api import sync_playwright

os.chdir(Path(__file__).resolve().parent)
out = Path("renders")
out.mkdir(exist_ok=True)
with sync_playwright() as pw:
    browser = pw.chromium.launch(args=["--allow-file-access-from-files"])
    page = browser.new_page(viewport={"width": 1920, "height": 1080})
    page.on("pageerror", lambda e: print(e, flush=True))
    page.goto(Path("index.html").resolve().as_uri())
    page.evaluate("window.ready")
    preview = "--call" in sys.argv
    if preview:
        sys.argv.remove("--call")
        page.evaluate("window.callPreview=true")

    def frame(n):
        return base64.b64decode(
            page.evaluate(
                """async n=>{
          await window.paintFrame(n);
          return document.querySelector("canvas").toDataURL("image/jpeg",.975).split(",")[1]
        }""",
                n,
            )
        )

    if len(sys.argv) > 1:
        for i in sys.argv[1:]:
            (out / f"{int(i):04}.jpg").write_bytes(frame(int(i)))
    else:
        cmd = "ffmpeg -v error -y -f image2pipe -framerate 30 -vcodec mjpeg -i - -vf scale=in_range=full:out_range=tv:out_color_matrix=bt709,format=yuv420p -colorspace bt709 -color_trc bt709 -color_primaries bt709 -c:v libx264 -threads 5 -preset fast -crf 18 -movflags +faststart renders/new.mp4"
        with sp.Popen(cmd.split(), stdin=sp.PIPE) as encoder:
            for n in range(1210):
                encoder.stdin.write(frame(n))
                if n % 60 == 0:
                    print(n, flush=True)
            encoder.stdin.close()
            if encoder.wait():
                raise RuntimeError("encode failed")
        (out / "new.mp4").replace(out / ("preview.mp4" if preview else "picture.mp4"))
    browser.close()
