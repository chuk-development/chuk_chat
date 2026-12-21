"""Bundle the editable canvas animation and local mix for offline playback."""

import base64
import mimetypes
import os
import subprocess
from pathlib import Path

os.chdir(Path(__file__).resolve().parent)
source = Path("index.html").read_text()
for script in ("capture/gsap.min.js", "hero.js", "compare.js", "film.js"):
    source = source.replace(
        f'<script src="{script}"></script>',
        "<script>" + Path(script).read_text() + "</script>",
    )
# Chromium builds without an AAC decoder need a second source.
subprocess.run(
    ["ffmpeg", "-v", "error", "-y", "-i", "mix.m4a", "-b:a", "192k", "capture/mix.mp3"],
    check=True,
)
source = source.replace('src="mix.m4a"', "controls").replace(
    "></audio>",
    '><source src="mix.m4a" type="audio/mp4"><source src="capture/mix.mp3" type="audio/mpeg"></audio>',
)
source = source.replace("img.src = url;", "img.src = embedded[url];")
assets = {}
for path in [Path("mix.m4a"), *Path("capture").iterdir()]:
    if path.suffix == ".png" and path.stem not in ("home0", "picker2", "picker4"):
        continue
    if path.name.startswith("frame-"):
        continue
    if path.suffix not in (".mp3", ".m4a", ".svg", ".ttf", ".png"):
        continue
    mime = mimetypes.guess_type(path)[0]
    uri = f"data:{mime};base64," + base64.b64encode(path.read_bytes()).decode()
    if path.suffix in (".png", ".svg"):
        assets[str(path)] = uri
    else:
        source = source.replace(str(path), uri)
source = source.replace("<body>", f"<body><script>const embedded={assets!r}</script>")
source = source.replace(
    "</body>",
    """<style>
body{display:grid;place-items:center;min-height:100vh}
main{width:min(100vw,calc((100vh - 70px)*16/9))}
canvas{width:100%;cursor:pointer}audio{display:block;width:90%;max-width:640px;margin:8px auto}
</style>
<script>
window.ready.then(()=>{
const sound=document.getElementById('mix');
const redraw=()=>window.draw(sound.currentTime);
function tick(){redraw(); if(!sound.paused)requestAnimationFrame(tick)}
sound.onplay=tick;
sound.onseeked=redraw;
document.querySelector('canvas').onclick=()=>sound.paused?sound.play():sound.pause();
});
</script></body>""",
)
Path("renders").mkdir(exist_ok=True)
Path("renders/Chuk-Sidekick.html").write_text(source)
