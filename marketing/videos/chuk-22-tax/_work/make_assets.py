#!/usr/bin/env python3
"""Episode 22 assets: the real ciphertext of the memory, plus the app icons.

1. Memory: notes_tools.dart _saveIdentityText -> EncryptionService.encrypt(trimmed) ->
   upsert user_preferences.identity_memory, envelope {"v":"1","kv":1,nonce,ciphertext,mac}
   (AES-256-GCM) = chukvid.cipher.encrypt_bytes. The plaintext is exactly the memory the film
   shows after the new line is saved. Neighbour rows (other users) are real ciphertext of
   placeholder text, only their envelopes are shown. Key random, thrown away.
2. Icons: HugeIcons SVGs from the repo (assets/icons/hugeicons, what AppIcon draws) and, where
   icon_map.dart has no HugeIcon, the Material glyph outline from Flutter's
   MaterialIcons-Regular.otf (AppIcon's fallback). work_outline = the workspace icon
   (Workspace._iconMap['work']).
Run once:  python3 _work/make_assets.py   -> _work/cipher.json, _work/gen/icons.json
"""
import json
import re
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[3]
sys.path.insert(0, str(HERE.parents[1] / "_lib"))
sys.path.insert(0, str(HERE))
from chukvid import cipher  # noqa: E402
from story import MEMORY  # noqa: E402

GEN = HERE / "gen"
GEN.mkdir(exist_ok=True)

key = cipher.new_key()
env, text = cipher.encrypt_bytes(MEMORY.encode(), key)
prefs = [{"user_id": cipher.uid(), "envelope": env, "text": text, "updated_at": "2026-12-11 09:42:30+00"}]
for n, when in ((140, "2026-12-10 22:14:09+00"), (58, "2026-12-09 07:31:55+00")):
    e, t = cipher.encrypt_bytes(("- " + "x" * n).encode(), cipher.new_key())
    prefs.append({"user_id": cipher.uid(), "envelope": e, "text": t, "updated_at": when})
(HERE / "cipher.json").write_text(json.dumps({"prefs": prefs}, indent=1))
print("memory", len(MEMORY.encode()), "B -> envelope", len(text), "chars, ct", len(env["ciphertext"]))

icons = {}
HUGE = REPO / "assets/icons/hugeicons"
for name in ("arrow-left02", "information-circle", "tick02", "arrow-down01"):
    svg = (HUGE / f"{name}.svg").read_text()
    vb = re.search(r'viewBox="([^"]+)"', svg).group(1)
    inner = re.search(r"<svg[^>]*>(.*)</svg>", svg, re.S).group(1).strip()
    inner = re.sub(r'stroke="#[0-9a-fA-F]+"', 'stroke="currentColor"', inner)
    inner = re.sub(r'fill="#[0-9a-fA-F]+"', 'fill="currentColor"', inner)
    icons[name] = {"viewBox": vb, "inner": inner, "kind": "huge"}

from fontTools.pens.svgPathPen import SVGPathPen  # noqa: E402
from fontTools.pens.transformPen import TransformPen  # noqa: E402
from fontTools.ttLib import TTFont  # noqa: E402

flutter = Path(shutil.which("flutter")).resolve().parents[1]
mi = TTFont(str(flutter / "bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf"))
cmap = mi.getBestCmap()
gs = mi.getGlyphSet()
upm = mi["head"].unitsPerEm
for name, cp in (("m-work-outline", 0xE6F4), ("m-open-in-full-rounded", 0xF0032), ("m-download-outlined", 0xEFF2)):
    pen = SVGPathPen(gs)
    s = 24 / upm
    gs[cmap[cp]].draw(TransformPen(pen, (s, 0, 0, -s, 0, 24 * (mi["hhea"].ascent / upm))))
    icons[name] = {"viewBox": "0 0 24 24", "inner": f'<path d="{pen.getCommands()}" fill="currentColor"/>', "kind": "material"}
(GEN / "icons.json").write_text(json.dumps(icons, indent=1))
print("icons", ", ".join(icons))
