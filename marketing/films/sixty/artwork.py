"""Centre the genuine mark and wordmark independently of the campaign tagline."""

from pathlib import Path
from io import BytesIO
import shutil
import sys
import xml.etree.ElementTree as ET
import cairosvg
from PIL import Image

repo = Path(__file__).resolve().parents[3]
art = Path(sys.argv[1])
art.mkdir(parents=True, exist_ok=True)
for path in ("logo", "wordmark"):
    root = ET.parse(repo / "assets" / f"{path}.svg").getroot()
    if path == "wordmark":
        # The second SVG group belongs to the application's longer, left-aligned line.
        root.remove(root[1])
    raw = cairosvg.svg2png(bytestring=ET.tostring(root), output_width=2200)
    mask = Image.open(BytesIO(raw)).getchannel("A")
    mask.crop(mask.getbbox()).save(art / f"{path}.png")
for face in ("LiberationMono-Regular.ttf", "Newsreader-Disp600.ttf"):
    shutil.copyfile(repo / "marketing/videos/_lib/assets/fonts" / face, art / face)
shutil.copyfile(
    repo / "marketing/videos/chuk-03-2am/assets/fonts/InterVariable.ttf",
    art / "InterVariable.ttf",
)
