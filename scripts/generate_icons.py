#!/usr/bin/env python3
"""Every app icon of every platform, from one source: assets/logo.svg.

The look (owner's choice, 2026-12-10): the logo in light grey on a near-black
plate, the logo large on it. The plate has the continuous-corner shape of a
macOS icon (a superellipse) on every desktop. A black logo on its own
vanished on dark desktops and taskbars.

    python3 scripts/generate_icons.py          # write all files
    python3 scripts/generate_icons.py --check  # exit 1 if a file is stale

Vector where the platform takes it:
- assets/app_icon/app_icon.svg       desktop master (Linux scalable, web favicon)
- assets/app_icon/app_icon_macos.svg macOS grid: 824 px plate on 1024
- assets/app_icon/app_icon_full.svg  full square (iOS, Play Store, web maskable)
- Android adaptive foreground and themed (Material You) layer as
  VectorDrawables, the plate as a colour resource.
Every PNG is rendered from these SVGs. Windows gets an .ico.

Needs cairosvg and Pillow (pip install cairosvg pillow).
"""
from __future__ import annotations

import argparse
import io
import math
import os
import re
import sys

import cairosvg
from PIL import Image, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOGO_SVG = os.path.join(ROOT, "assets", "logo.svg")

PLATE = "#18191A"   # near black, neutral
LOGO = "#E4E6E7"    # Plane's primary text grey

C = 1024            # canvas of every master
LOGO_ON_PLATE = 0.72  # logo ink height as a share of the plate side

# Plate side per master. Desktop: a small margin (Linux, Windows, web, tray).
# macOS: Apple's icon grid, 824 on 1024, room for the shadow.
DESKTOP_PLATE = 912
MACOS_PLATE = 824
FULL_LOGO = 0.66      # full-square masters: the system rounds the corners
ADAPTIVE_LOGO = 0.52  # Android 108 dp layer, inside the 66 dp safe zone
MASKABLE_LOGO = 0.56  # web maskable, inside the 80 % safe circle


# ── the logo ────────────────────────────────────────────────────────────
def _logo_paths() -> list[str]:
    return re.findall(r'<path d="([^"]+)"', open(LOGO_SVG).read())


def _logo_bbox() -> tuple[float, float, float, float]:
    """Ink box of the logo in its own viewBox units (0..500)."""
    png = cairosvg.svg2png(bytestring=open(LOGO_SVG, "rb").read(), output_width=2000, output_height=2000)
    im = Image.open(io.BytesIO(png)).convert("RGBA")
    l, t, r, b = im.getbbox()
    k = 500 / 2000
    return l * k, t * k, r * k, b * k


BBOX = _logo_bbox()


def _logo_transform(cx: float, cy: float, height: float) -> tuple[float, float, float, float]:
    """(sx, sy, tx, ty) that put the logo's ink, [height] tall, centred on
    (cx, cy). The source path is in tenths with y flipped (potrace)."""
    bx0, by0, bx1, by1 = BBOX
    k = height / (by1 - by0)
    w = (bx1 - bx0) * k
    ox, oy = cx - w / 2, cy - height / 2
    # svg units: u = 0.1 x, v = 500 - 0.1 y ; view = k (u - bx0) + ox
    return k * 0.1, -k * 0.1, ox - k * bx0, k * (500 - by0) + oy


def logo_group(color: str, cx: float, cy: float, height: float) -> str:
    sx, sy, tx, ty = _logo_transform(cx, cy, height)
    paths = "".join(f'<path d="{d}"/>' for d in _logo_paths())
    return (f'<g fill="{color}" transform="translate({tx:.3f} {ty:.3f}) '
            f'scale({sx:.6f} {sy:.6f})">{paths}</g>')


# ── the plate ───────────────────────────────────────────────────────────
def squircle_path(cx: float, cy: float, side: float, n: float = 5.0, steps: int = 720) -> str:
    """The continuous-corner plate (superellipse, |x|^n + |y|^n = r^n)."""
    r = side / 2
    pts = []
    for i in range(steps):
        t = 2 * math.pi * i / steps
        c, s = math.cos(t), math.sin(t)
        x = r * math.copysign(abs(c) ** (2 / n), c)
        y = r * math.copysign(abs(s) ** (2 / n), s)
        pts.append(f"{cx + x:.2f} {cy + y:.2f}")
    return "M" + " L".join(pts) + " Z"


def svg_doc(body: str) -> str:
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" '
            f'viewBox="0 0 {C} {C}">{body}</svg>\n')


def desktop_svg() -> str:
    h = DESKTOP_PLATE * LOGO_ON_PLATE
    return svg_doc(f'<path fill="{PLATE}" d="{squircle_path(C / 2, C / 2, DESKTOP_PLATE)}"/>'
                   + logo_group(LOGO, C / 2, C / 2, h))


def macos_svg() -> str:
    # Apple's grid centres the 824 plate a little above the middle (the
    # shadow sits below it): plate top at 100, bottom at 924.
    h = MACOS_PLATE * LOGO_ON_PLATE
    return svg_doc(f'<path fill="{PLATE}" d="{squircle_path(C / 2, C / 2, MACOS_PLATE)}"/>'
                   + logo_group(LOGO, C / 2, C / 2, h))


def full_svg(share: float = FULL_LOGO) -> str:
    return svg_doc(f'<rect width="{C}" height="{C}" fill="{PLATE}"/>'
                   + logo_group(LOGO, C / 2, C / 2, C * share))


# ── Android vectors ─────────────────────────────────────────────────────
def android_vector(color: str) -> str:
    """Adaptive-icon layer (108 dp) with the logo, as a VectorDrawable."""
    sx, sy, tx, ty = _logo_transform(54, 54, 108 * ADAPTIVE_LOGO)
    paths = "\n".join(
        f'        <path android:fillColor="{color}" android:pathData="{" ".join(d.split())}"/>'
        for d in _logo_paths())
    return f'''<?xml version="1.0" encoding="utf-8"?>
<!-- Generated by scripts/generate_icons.py from assets/logo.svg. Do not edit. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <group
        android:translateX="{tx:.4f}"
        android:translateY="{ty:.4f}"
        android:scaleX="{sx:.6f}"
        android:scaleY="{sy:.6f}">
{paths}
    </group>
</vector>
'''


ADAPTIVE_XML = '''<?xml version="1.0" encoding="utf-8"?>
<!-- Generated by scripts/generate_icons.py. The monochrome layer is what
     Android 13+ tints for themed (Material You) icons. -->
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@drawable/ic_launcher_foreground"/>
    <monochrome android:drawable="@drawable/ic_launcher_monochrome"/>
</adaptive-icon>
'''

BACKGROUND_XML = f'''<?xml version="1.0" encoding="utf-8"?>
<!-- Generated by scripts/generate_icons.py. The launcher icon's plate. -->
<resources>
    <color name="ic_launcher_background">{PLATE}</color>
</resources>
'''


# ── rendering ───────────────────────────────────────────────────────────
def render(svg: str, px: int) -> Image.Image:
    png = cairosvg.svg2png(bytestring=svg.encode(), output_width=px, output_height=px)
    return Image.open(io.BytesIO(png)).convert("RGBA")


def with_macos_shadow(icon: Image.Image) -> Image.Image:
    """Apple's template shadow under the plate: soft, a little below."""
    s = icon.width / C
    alpha = icon.split()[3]
    shadow = Image.new("RGBA", icon.size, (0, 0, 0, 0))
    shadow.putalpha(alpha.point(lambda a: int(a * 0.30)))
    shadow = shadow.filter(ImageFilter.GaussianBlur(max(1, 14 * s)))
    out = Image.new("RGBA", icon.size, (0, 0, 0, 0))
    out.alpha_composite(shadow, (0, round(10 * s)))
    out.alpha_composite(icon)
    return out


def png_bytes(im: Image.Image, opaque: bool = False) -> bytes:
    buf = io.BytesIO()
    (im.convert("RGB") if opaque else im).save(buf, format="PNG", optimize=True)
    return buf.getvalue()


def outputs() -> dict[str, bytes]:
    desk, mac, full, mask = desktop_svg(), macos_svg(), full_svg(), full_svg(MASKABLE_LOGO)
    out: dict[str, bytes] = {
        "assets/app_icon/app_icon.svg": desk.encode(),
        "assets/app_icon/app_icon_macos.svg": mac.encode(),
        "assets/app_icon/app_icon_full.svg": full.encode(),
        "web/favicon.svg": desk.encode(),
    }

    # Web, Linux packages, tray, notifications, extension.
    for px in (192, 512):
        out[f"web/icons/Icon-{px}.png"] = png_bytes(render(desk, px))
        out[f"web/icons/Icon-maskable-{px}.png"] = png_bytes(render(mask, px), opaque=True)
    out["web/favicon.png"] = png_bytes(render(desk, 128))
    out["extension/icons/icon-128.png"] = png_bytes(render(desk, 128))

    # macOS: Apple's grid plus its shadow.
    for px in (16, 32, 64, 128, 256, 512, 1024):
        out[f"macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{px}.png"] = png_bytes(
            with_macos_shadow(render(mac, px)))

    # iOS: opaque full square, the system rounds it.
    ios = {
        "20x20@1x": 20, "20x20@2x": 40, "20x20@3x": 60,
        "29x29@1x": 29, "29x29@2x": 58, "29x29@3x": 87,
        "40x40@1x": 40, "40x40@2x": 80, "40x40@3x": 120,
        "60x60@2x": 120, "60x60@3x": 180,
        "76x76@1x": 76, "76x76@2x": 152, "83.5x83.5@2x": 167,
        "1024x1024@1x": 1024,
    }
    for name, px in ios.items():
        out[f"ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-{name}.png"] = png_bytes(
            render(full, px), opaque=True)

    # Android: vector adaptive layers (API 26+), PNG only for older phones.
    res = "android/app/src/main/res"
    out[f"{res}/drawable/ic_launcher_foreground.xml"] = android_vector(LOGO).encode()
    out[f"{res}/drawable/ic_launcher_monochrome.xml"] = android_vector("#FFFFFFFF").encode()
    out[f"{res}/values/ic_launcher_background.xml"] = BACKGROUND_XML.encode()
    out[f"{res}/mipmap-anydpi-v26/ic_launcher.xml"] = ADAPTIVE_XML.encode()
    for dens, px in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
        out[f"{res}/mipmap-{dens}/ic_launcher.png"] = png_bytes(render(desk, px))

    # Play Store listing icon: 512, opaque, full square.
    for loc in ("en-US", "de-DE"):
        out[f"fastlane/metadata/android/{loc}/images/icon.png"] = png_bytes(render(full, 512), opaque=True)

    # Windows.
    buf = io.BytesIO()
    render(desk, 256).save(buf, format="ICO", sizes=[(s, s) for s in (16, 24, 32, 48, 64, 128, 256)])
    out["windows/runner/resources/app_icon.ico"] = buf.getvalue()
    return out


# Old raster layers the vectors replace.
OBSOLETE = [f"android/app/src/main/res/mipmap-{d}/ic_launcher_{layer}.png"
            for d in ("mdpi", "hdpi", "xhdpi", "xxhdpi", "xxxhdpi")
            for layer in ("background", "foreground", "monochrome")]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="only report stale files")
    args = ap.parse_args()

    stale = []
    for rel, data in outputs().items():
        path = os.path.join(ROOT, rel)
        current = open(path, "rb").read() if os.path.exists(path) else None
        if current == data:
            continue
        stale.append(rel)
        if not args.check:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "wb") as f:
                f.write(data)
    for rel in OBSOLETE:
        path = os.path.join(ROOT, rel)
        if os.path.exists(path):
            stale.append(rel)
            if not args.check:
                os.remove(path)
    if args.check:
        for rel in stale:
            print(f"stale: {rel}")
        return 1 if stale else 0
    print(f"{len(stale)} files written or removed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
