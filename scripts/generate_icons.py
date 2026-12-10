#!/usr/bin/env python3
"""Every app icon of every platform, from one source: assets/logo.svg.

The look (owner's choice, 2026-12-10): the logo in light grey on a near-black
plate. The logo stays as it is; only its colour and the plate change. A black
logo on its own vanished on dark desktops and taskbars.

    python3 scripts/generate_icons.py          # write all files
    python3 scripts/generate_icons.py --check  # exit 1 if a file is stale

Shapes per platform:
- Desktop (Linux, Windows, macOS, web, tray, notifications, extension):
  a rounded square (superellipse) with a margin, transparent around it.
- iOS and the Play Store: a full square; the system cuts the corners itself.
- Android adaptive: plate as background, logo as foreground inside the safe
  zone, logo alone as the themed (monochrome) layer; the launcher masks it.

Needs cairosvg and Pillow (pip install cairosvg pillow).
"""
from __future__ import annotations

import argparse
import io
import os
import sys

import cairosvg
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SVG_PATH = os.path.join(ROOT, "assets", "logo.svg")

PLATE = "#18191A"   # near black, neutral
LOGO = "#E4E6E7"    # Plane's primary text grey

MASTER = 1024
DESKTOP_INSET = 56 / 1024   # air around the plate (freedesktop/Windows/macOS)
DESKTOP_LOGO = 0.56         # logo height as a share of the canvas
FULL_LOGO = 0.60            # iOS / Play: full-square plate, the OS rounds it
ADAPTIVE_LOGO = 0.50        # Android foreground: inside the 66/108 safe zone
MASKABLE_LOGO = 0.50        # web maskable: inside the 80 % safe circle


def _hex(c: str) -> tuple[int, int, int, int]:
    c = c.lstrip("#")
    return int(c[0:2], 16), int(c[2:4], 16), int(c[4:6], 16), 255


def glyph(color: str, size: int) -> Image.Image:
    """The logo in [color], trimmed to its ink, about [size] px tall."""
    svg = open(SVG_PATH).read().replace('fill="#000000"', f'fill="{color}"')
    png = cairosvg.svg2png(bytestring=svg.encode(), output_width=size, output_height=size)
    im = Image.open(io.BytesIO(png)).convert("RGBA")
    return im.crop(im.getbbox())


def squircle_mask(size: int, inset: float, n: float = 5.0, ss: int = 4) -> Image.Image:
    big = size * ss
    mask = Image.new("L", (big, big), 0)
    draw = ImageDraw.Draw(mask)
    c = big / 2
    r = (size / 2 - inset) * ss
    for y in range(big):
        dy = abs(y + 0.5 - c) / r
        if dy > 1:
            continue
        dx = (1 - dy ** n) ** (1 / n) * r
        draw.line([(c - dx, y), (c + dx, y)], fill=255)
    return mask.resize((size, size), Image.LANCZOS)


def place(base: Image.Image, logo: Image.Image, share: float) -> Image.Image:
    s = base.width
    g = logo.copy()
    g.thumbnail((int(s * share), int(s * share)), Image.LANCZOS)
    base.alpha_composite(g, ((s - g.width) // 2, (s - g.height) // 2))
    return base


def desktop_master() -> Image.Image:
    im = Image.new("RGBA", (MASTER, MASTER), (0, 0, 0, 0))
    im.paste(Image.new("RGBA", im.size, _hex(PLATE)), (0, 0),
             squircle_mask(MASTER, DESKTOP_INSET * MASTER))
    return place(im, glyph(LOGO, MASTER), DESKTOP_LOGO)


def full_master(share: float = FULL_LOGO) -> Image.Image:
    im = Image.new("RGBA", (MASTER, MASTER), _hex(PLATE))
    return place(im, glyph(LOGO, MASTER), share)


def plate_only() -> Image.Image:
    return Image.new("RGBA", (MASTER, MASTER), _hex(PLATE))


def logo_only(color: str, share: float) -> Image.Image:
    return place(Image.new("RGBA", (MASTER, MASTER), (0, 0, 0, 0)), glyph(color, MASTER), share)


def sized(master: Image.Image, px: int, opaque: bool = False) -> Image.Image:
    im = master.resize((px, px), Image.LANCZOS)
    return im.convert("RGB") if opaque else im


def outputs() -> dict[str, Image.Image]:
    desk = desktop_master()
    full = full_master()
    out: dict[str, Image.Image] = {}

    # Web, Linux packages (flatpak, AppImage, deb read web/icons), tray.
    for px in (192, 512):
        out[f"web/icons/Icon-{px}.png"] = sized(desk, px)
        out[f"web/icons/Icon-maskable-{px}.png"] = sized(full_master(MASKABLE_LOGO), px, opaque=True)
    out["web/favicon.png"] = sized(desk, 128)
    out["extension/icons/icon-128.png"] = sized(desk, 128)

    # macOS app bundle.
    for px in (16, 32, 64, 128, 256, 512, 1024):
        out[f"macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{px}.png"] = sized(desk, px)

    # iOS: opaque, full square.
    ios = {
        "20x20@1x": 20, "20x20@2x": 40, "20x20@3x": 60,
        "29x29@1x": 29, "29x29@2x": 58, "29x29@3x": 87,
        "40x40@1x": 40, "40x40@2x": 80, "40x40@3x": 120,
        "60x60@2x": 120, "60x60@3x": 180,
        "76x76@1x": 76, "76x76@2x": 152, "83.5x83.5@2x": 167,
        "1024x1024@1x": 1024,
    }
    for name, px in ios.items():
        out[f"ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-{name}.png"] = sized(full, px, opaque=True)

    # Android: legacy icon plus the three adaptive layers.
    legacy = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
    fg = logo_only(LOGO, ADAPTIVE_LOGO)
    mono = logo_only("#FFFFFF", ADAPTIVE_LOGO)
    bg = plate_only()
    for dens, px in legacy.items():
        layer = px * 108 // 48
        res = f"android/app/src/main/res/mipmap-{dens}"
        out[f"{res}/ic_launcher.png"] = sized(desk, px)
        out[f"{res}/ic_launcher_background.png"] = sized(bg, layer, opaque=True)
        out[f"{res}/ic_launcher_foreground.png"] = sized(fg, layer)
        out[f"{res}/ic_launcher_monochrome.png"] = sized(mono, layer)

    # Play Store listing icon: 512, opaque, full square.
    for loc in ("en-US", "de-DE"):
        out[f"fastlane/metadata/android/{loc}/images/icon.png"] = sized(full, 512, opaque=True)
    return out


def write_ico(master: Image.Image) -> bytes:
    buf = io.BytesIO()
    master.save(buf, format="ICO", sizes=[(s, s) for s in (16, 24, 32, 48, 64, 128, 256)])
    return buf.getvalue()


def encode(im: Image.Image) -> bytes:
    buf = io.BytesIO()
    im.save(buf, format="PNG", optimize=True)
    return buf.getvalue()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="only report stale files")
    args = ap.parse_args()

    files = {path: encode(im) for path, im in outputs().items()}
    files["windows/runner/resources/app_icon.ico"] = write_ico(desktop_master())

    stale = []
    for rel, data in files.items():
        path = os.path.join(ROOT, rel)
        current = open(path, "rb").read() if os.path.exists(path) else None
        if current == data:
            continue
        stale.append(rel)
        if not args.check:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "wb") as f:
                f.write(data)
    if args.check:
        for rel in stale:
            print(f"stale: {rel}")
        return 1 if stale else 0
    print(f"{len(files)} icons, {len(stale)} written")
    return 0


if __name__ == "__main__":
    sys.exit(main())
