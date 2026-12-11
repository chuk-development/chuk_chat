#!/usr/bin/env python3
"""Episode 20 assets: real ciphertext of the workspace row, icons, the lock emoji.

1. Workspace "Side project": name, description and custom instructions go into ONE envelope,
   like WorkspaceStorageService.sealedProjectColumns -> EncryptedMeta.encode:
   jsonEncode({"v":1,"tbl":"projects","row":<id>,"name","description","custom_system_prompt"}),
   then EncryptionService.encrypt -> {"v":"1","kv":1,"nonce","ciphertext","mac"} (AES-256-GCM).
   Plain columns keep the placeholder: name = "🔒", description = NULL,
   custom_system_prompt = NULL (same as episode 12). Neighbour rows: real ciphertext of other,
   plausible workspaces. The key is random and thrown away.
2. Icons: HugeIcons SVGs from the repo (what AppIcon draws) and, where icon_map has none, the
   Material glyph outline from Flutter's MaterialIcons font (episode 12's method).
   Workspace("Side project"): displayColor index 11 = #64748B (Slate), displayIcon index 13 =
   rocket_launch_outlined (`dart run _work/ws_hash.dart`).
3. The lock emoji subset from Noto Color Emoji (the "🔒" placeholder in the table).
Run once:  python3 _work/make_assets.py   -> _work/cipher.json, _work/gen/*
"""
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[3]
sys.path.insert(0, str(HERE.parents[1] / "_lib"))
sys.path.insert(0, str(HERE))
from chukvid import cipher  # noqa: E402
from story import WS_DESC, WS_NAME, WS_PROMPT  # noqa: E402

GEN = HERE / "gen"
GEN.mkdir(exist_ok=True)


def dart_json(obj):
    return json.dumps(obj, separators=(",", ":"), ensure_ascii=False)


def seal_meta(key, row, fields):
    body = {"v": 1, "tbl": "projects", "row": row}
    body.update({k: v for k, v in fields.items() if v is not None})
    plain = dart_json(body)
    env, text = cipher.encrypt_bytes(plain.encode(), key)
    return env, text, plain


key = cipher.new_key()
rows = []
for name, desc, prompt, when in (
        (WS_NAME, WS_DESC, WS_PROMPT, "2026-12-11 09:41:12+00"),
        ("Garden", "Raised beds, what to plant when.", "Short answers, metric units.", "2026-12-04 17:22:51+00"),
        ("Spanish", None, "Correct my Spanish gently.", "2026-11-28 08:03:19+00")):
    rid = cipher.uid()
    e, t, p = seal_meta(key, rid, {"name": name, "description": desc, "custom_system_prompt": prompt})
    rows.append({"id": rid, "envelope": e, "text": t, "plain_len": len(p.encode()), "updated_at": when})

(HERE / "cipher.json").write_text(json.dumps({"user_id": cipher.uid(), "workspaces": rows}, indent=1, ensure_ascii=False))
print("encrypted_meta plain", rows[0]["plain_len"], "B -> envelope", len(rows[0]["text"]), "chars, ct",
      len(rows[0]["envelope"]["ciphertext"]))

# ------------------------------------------------------------------ icons
icons = {}
HUGE = REPO / "assets/icons/hugeicons"
for name in ("arrow-left02", "file01", "message01", "settings01", "settings02"):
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
for name, cp in (("m-rocket-launch-outlined", 0xF0653), ("m-save", 0xE550)):
    pen = SVGPathPen(gs)
    s = 24 / upm
    gs[cmap[cp]].draw(TransformPen(pen, (s, 0, 0, -s, 0, 24 * (mi["hhea"].ascent / upm))))
    icons[name] = {"viewBox": "0 0 24 24", "inner": f'<path d="{pen.getCommands()}" fill="currentColor"/>',
                   "kind": "material"}
(GEN / "icons.json").write_text(json.dumps(icons, indent=1))
print("icons", ", ".join(icons))

# ------------------------------------------------------------------ the lock emoji
subprocess.run([sys.executable, "-m", "fontTools.subset", "/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf",
                "--unicodes=U+1F512", f"--output-file={GEN / 'lock-emoji.ttf'}"], check=True)
print("emoji subset", (GEN / "lock-emoji.ttf").stat().st_size, "bytes")
