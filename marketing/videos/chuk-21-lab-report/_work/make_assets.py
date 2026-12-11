#!/usr/bin/env python3
"""Episode 21 assets: the fictional lab sheet, the photo of it, and the real ciphertext.

1. pieces.sheet_page() flat (no desk, no ink) -> gen/lab-sheet.png (s01 paper). The two
   pen loops (around "4.9 H" and around "0.4 – 4.0") and the "?" are computed from the
   measured boxes -> gen/ink.json, drawn on top in the film.
2. The same sheet as a phone photo on a desk with the ink on it -> gen/lab-photo.jpg,
   stored 1440x1920 like ImageCompressionService (the photo the user attaches).
3. Those exact JPEG bytes -> EncryptionService.encryptBytes envelope (AES-256-GCM, v "1",
   random key thrown away). That JSON is what Storage holds at images/<uid>/<uuid>.enc.
4. Neighbour objects of the same user: real ciphertext of random bytes (names/sizes only).
Run once:  python3 _work/make_assets.py   -> _work/gen/*, _work/cipher.json
"""
import json
import os
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "_lib"))
sys.path.insert(0, str(HERE))
from chukvid import cipher  # noqa: E402
from chukvid.core import launch_chrome  # noqa: E402
from playwright.sync_api import sync_playwright  # noqa: E402
from PIL import Image  # noqa: E402
import pieces  # noqa: E402

GEN = HERE / "gen"
GEN.mkdir(exist_ok=True)

with sync_playwright() as p:
    b = launch_chrome(p)
    pg = b.new_page(viewport={"width": pieces.PAPER_W, "height": pieces.PAPER_H})
    pg.set_content(pieces.sheet_page(desk=False))
    pg.wait_for_timeout(300)
    pg.screenshot(path=str(GEN / "lab-sheet.png"), omit_background=True)
    boxes = pg.evaluate("""() => ['t-val', 't-ref', 'row-tsh'].map(id => {
        const r = document.getElementById(id).getBoundingClientRect();
        return [r.left, r.top, r.width, r.height]; })""")
    val, ref, row = boxes
    qx = 30                                        # left margin, beside the TSH row
    qy = row[1] + row[3] / 2 - 46
    geo = {"loops": [pieces.pen_ellipse(val, 21, pad=(28, 22)),
                     pieces.pen_ellipse(ref, 7, pad=(26, 22))],
           "query": list(pieces.pen_query(qx, qy, 1.05)),
           "boxes": {"val": val, "ref": ref, "row": row}}
    (GEN / "ink.json").write_text(json.dumps(geo, indent=1))

    pg2 = b.new_page(viewport={"width": 1500, "height": 2000})
    pg2.set_content(pieces.sheet_page(desk=True, ink=pieces.circles_svg(geo, 6)))
    pg2.wait_for_timeout(300)
    pg2.screenshot(path=str(GEN / "lab-photo.png"))
    b.close()

Image.open(GEN / "lab-photo.png").convert("RGB").resize((1440, 1920), Image.LANCZOS).save(
    GEN / "lab-photo.jpg", quality=86)
(GEN / "lab-photo.png").unlink()

jpg = (GEN / "lab-photo.jpg").read_bytes()
key = cipher.new_key()
env, env_text = cipher.encrypt_bytes(jpg, key)

others = []
for n, suffix, when in ((398_114, ".enc", "2026-12-08 17:26"), (1_118_402, ".file.enc", "2026-12-02 11:03"),
                        (251_776, ".enc", "2026-11-27 20:48"), (702_391, ".enc", "2026-11-19 08:12")):
    _, t = cipher.encrypt_bytes(os.urandom(n), key)
    others.append({"name": cipher.uid() + suffix, "bytes": len(t.encode()), "modified": when})

out = {
    "user_id": cipher.uid(),
    "object": cipher.uid() + ".enc",
    "jpg_bytes": len(jpg),
    "object_bytes": len(env_text.encode()),
    "modified": "2026-12-11 09:41",
    "envelope": env,
    "others": others,
}
(HERE / "cipher.json").write_text(json.dumps(out, indent=1))
print("jpg", len(jpg), "->", cipher.human_bytes(len(jpg)), "| object", out["object_bytes"], "->",
      cipher.human_bytes(out["object_bytes"]), "| ct chars", len(env["ciphertext"]))
