"""Draw frames of film.html.

    python3 render.py wide|tall 0 83 451     stills  -> _scratch/ask/work/s_<fmt>
    python3 render.py wide|tall              the film, without sound

Fast moves get a 180 degree shutter: many moments of one frame, averaged in
linear light. WORKERS=n splits the film over n browsers.
"""

import os
import subprocess as sp
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import cv2
import numpy as np
from playwright.sync_api import sync_playwright

here = Path(__file__).resolve().parent
ask = here.parents[2] / "_scratch/ask"
N = 591
# first and last frame, moments per frame
MOVES = [(83, 87, 32), (88, 95, 16), (102, 109, 20), (116, 123, 20), (249, 255, 24), (256, 268, 10), (290, 294, 20), (295, 301, 8),
         (309, 315, 8), (323, 329, 8), (337, 344, 8), (397, 401, 24), (402, 413, 10), (443, 447, 48),
         (448, 453, 12), (517, 520, 32), (521, 527, 12)]
TO_LINEAR = (np.arange(256) / 255.0).astype(np.float32) ** 2.2


def frames(fmt, numbers, folder):
    folder.mkdir(parents=True, exist_ok=True)
    w, h = (1080, 1920) if fmt == "tall" else (1920, 1080)
    views = ask / f"app/{fmt}/views.json"
    with sync_playwright() as pw:
        b = pw.chromium.launch(
            channel=os.environ.get("CHANNEL") or None,
            args=["--allow-file-access-from-files", "--force-color-profile=srgb"],
        )
        page = b.new_page(viewport={"width": w, "height": h})
        page.on("pageerror", lambda e: print("PAGE", e, flush=True))
        page.add_init_script(f"window.__views={views.read_text() if views.exists() else '{}'}")
        page.goto(f"{(here / 'film.html').as_uri()}?fmt={fmt}")
        page.evaluate("window.ready")

        def shot(t):
            page.evaluate("f=>draw(f)", t)
            return cv2.imdecode(np.frombuffer(page.screenshot(type="png"), np.uint8), cv2.IMREAD_COLOR)

        for n in numbers:
            m = next((m for a, z, m in MOVES if a <= n <= z), 1)
            if m > 1:
                light = sum(TO_LINEAR[shot(n + k / m / 2)] for k in range(m)) / m
                im = np.clip(light ** (1 / 2.2) * 255 + 0.5, 0, 255).astype(np.uint8)
            else:
                im = shot(n)
            cv2.imwrite(str(folder / f"{n:03}.png"), im, [cv2.IMWRITE_PNG_COMPRESSION, 1])
        b.close()


if __name__ == "__main__":
    fmt = sys.argv[1]
    if len(sys.argv) > 2:
        frames(fmt, [int(n) for n in sys.argv[2:]], ask / f"work/s_{fmt}")
        raise SystemExit
    folder, k = ask / f"work/f_{fmt}", int(os.environ.get("WORKERS", 3))
    with ProcessPoolExecutor(k) as pool:
        list(pool.map(frames, [fmt] * k, [range(i, N, k) for i in range(k)], [folder] * k))
    sp.run(
        f"ffmpeg -v error -y -r 30 -i {folder}/%03d.png "
        "-vf scale=in_range=full:out_range=tv:out_color_matrix=bt709:flags=accurate_rnd+full_chroma_int,format=yuv420p "
        "-colorspace bt709 -color_trc bt709 -color_primaries bt709 -color_range tv "
        f"-c:v libx264 -profile:v high -threads 6 -preset slow -crf 13 -g 30 {ask}/work/{fmt}.mp4".split(),
        check=True,
    )
