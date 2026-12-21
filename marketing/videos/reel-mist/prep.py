"""Stage local media. The reference and its audio never enter the source tree."""

from pathlib import Path
import hashlib
import os
import shutil
import subprocess as sp

os.chdir(Path(__file__).resolve().parent)
media = Path("media")
media.mkdir(exist_ok=True)
for name, expected in [
    (
        "Anton-Regular.ttf",
        "a4ba3a92350ebb031da0cb47630ac49eb265082ca1bc0450442f4a83ab947cab",
    ),
    ("OFL.txt", "ee67e6ee22790b7929f1a3769ca2801d565c64b5a9096942c1adf5596de9c9e4"),
]:
    target = media / name
    if not target.exists():
        sp.run(
            [
                "curl",
                "-fsSL",
                "https://raw.githubusercontent.com/google/fonts/main/ofl/anton/" + name,
                "-o",
                target,
            ],
            check=True,
        )
    if hashlib.sha256(target.read_bytes()).hexdigest() != expected:
        raise ValueError(f"Check upstream asset change for {name}")
for source in Path("../reel-features/media").iterdir():
    if source.is_dir():
        shutil.copytree(source, media / source.name, dirs_exist_ok=True)
    elif source.suffix in (".png", ".svg", ".js", ".ttf"):
        shutil.copy(source, media)
shutil.copy("../../../assets/fonts/JetBrainsMono-wght.ttf", media)
