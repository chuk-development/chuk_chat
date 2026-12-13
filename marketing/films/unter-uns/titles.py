"""Beat sheet. Position and animate glyphs on the 25 fps time base."""

from functools import lru_cache
import math
import cv2 as cv
import numpy as np
from PIL import Image, ImageFont, ImageDraw

# In, out, line, type size, motion. Slashes mark deliberate line breaks.
CUES = [
    (2.80, 3.40, "Wie", 166, "hold"),
    (3.40, 4.12, "kündige", 179, "fall"),
    (4.12, 5.00, "ich?", 257, "push"),
    (5.00, 5.88, "Oder", 150, "hold"),
    (5.88, 7.36, "wie kriege ich", 135, "type"),
    (7.36, 8.68, "15 %", 295, "rise"),
    (8.68, 10.32, "mehr Gehalt?", 158, "push"),
    (10.72, 12.00, "Wie viele", 155, "dust"),
    (12.00, 13.48, "Brötchen", 184, "rise"),
    (13.48, 14.16, "sind", 140, "hold"),
    (14.16, 14.80, "eine", 140, "hold"),
    (14.80, 16.40, "Monatsmiete?", 153, "push"),
    (16.40, 18.28, "Und wie viele", 135, "type"),
    (18.28, 20.56, "für die eigene/Bäckerei?", 128, "lift"),
    (20.56, 21.64, "Wie sage ich", 127, "hold"),
    (21.64, 22.96, "Papa,", 177, "lift"),
    (22.96, 24.88, "dass er mir fehlt?", 132, "hold"),
    (24.88, 26.76, "Nach sieben Jahren?", 122, "type"),
    (26.76, 28.72, "Wie fange ich an?", 124, "fall"),
    (29.12, 32.16, "Mit zwei Worten.", 107, "reply"),
    (39.00, 41.56, "Gehaltsgespräch üben", 81, "mono"),
    (41.56, 44.24, "Startkosten berechnen", 81, "mono"),
    (44.24, 46.44, "Erste Worte finden", 81, "mono"),
    (46.44, 47.96, "Frag ruhig.", 167, "hold"),
    (47.96, 49.00, "Auch das.", 167, "hold"),
]


@lru_cache(None)
def font(size, kind):
    if kind == "serif":
        return ImageFont.truetype("art/Newsreader-Disp600.ttf", size)
    if kind == "mono":
        return ImageFont.truetype("art/LiberationMono-Regular.ttf", size)
    f = ImageFont.truetype("art/InterVariable.ttf", size)
    f.set_variation_by_axes([32, 525])
    return f


@lru_cache(None)
def glyph(line, size, kind):
    face = font(size, kind)
    x, y, r, b = face.getbbox(line)
    canvas = Image.new("L", (r - x + 10, b - y + 10))
    ImageDraw.Draw(canvas).text((5 - x, 5 - y), line, font=face, fill=255)
    return np.array(canvas)


@lru_cache(None)
def logo(width):
    img = Image.new("L", (width, round(width * 0.18)))
    for name, scale, x in [("logo", 0.18, 0), ("wordmark", 0.79, 0.21)]:
        tile = Image.open("art/draft-" + name + ".png").getchannel("A")
        tile.thumbnail((round(width * scale), width), Image.Resampling.LANCZOS)
        img.paste(tile, (round(x * width), (img.height - tile.height) // 2))
    return np.array(img)


def put(mask, tile, x, y, scale=1):
    if abs(scale - 1) > 0.001:
        tile = cv.resize(tile, None, fx=scale, fy=scale, interpolation=cv.INTER_LINEAR)
    h, w = tile.shape
    x0, y0 = round(x - w / 2), round(y - h / 2)
    a, b = max(0, x0), max(0, y0)
    c, d = min(mask.shape[1], x0 + w), min(mask.shape[0], y0 + h)
    if a < c and b < d:
        cv.max(
            mask[b:d, a:c], tile[b - y0 : d - y0, a - x0 : c - x0], dst=mask[b:d, a:c]
        )


@lru_cache(None)
def fit(line, size, kind, limit):
    return min(size, math.floor(size * limit / font(size, kind).getlength(line)))


def draw(mask, t):
    h, w = mask.shape
    port = w < h
    if t < 2.8 or t >= 49:
        last = t >= 49
        put(mask, logo(768 if port else 855), w / 2, h / 2 - (101 if last else 0))
        if last:
            put(
                mask,
                glyph(
                    "KI-Chat mit verschlüsseltem Verlauf.", 47 if port else 55, "sans"
                ),
                w / 2,
                h / 2 + 91,
            )
            put(mask, glyph("chuk.chat", 42, "mono"), w / 2, h / 2 + 194)
        return
    for a, b, copy, size, effect in CUES:
        if not a <= t < b:
            continue
        dt, remaining = t - a, b - t
        alpha = min(1, dt / 0.30) if effect == "reply" else 1
        kind = {"mono": "mono", "reply": "sans"}.get(effect, "serif")
        lines = copy.split("/")
        size = min(fit(s, size, kind, int(w * (0.81 if port else 0.79))) for s in lines)
        x, y = w * 0.5, h * 0.5
        if effect in ("mono", "reply", "lift") or a in (20.56, 22.96, 26.76):
            y = h * (0.655 if port else 0.755)
        if effect == "reply":
            put(mask, logo(440), x, y - size * 0.66 - 63)
        for i, line in enumerate(lines):
            cy = y + (i - (len(lines) - 1) / 2) * size * 0.98
            if effect == "type":
                line = line[: 1 + int(dt * len(line) / 0.62 / (b - a))]
            if effect in ("dust", "fall", "rise"):
                face = font(size, kind)
                left = x - face.getlength(line) / 2
                for j, letter in enumerate(line):
                    if letter == " ":
                        continue
                    u = j / len(line)
                    dy = 0
                    if effect == "fall":
                        dy = 1000 * max(0, 1 - remaining / (0.15 + 0.28 * u)) ** 2
                    if effect == "dust":
                        dy = (
                            -size
                            * 1.9
                            * max(0, 1 - dt / (0.17 + 0.28 * abs(math.sin(4 * j)))) ** 3
                        )
                    if effect == "rise":
                        dy = size * 1.25 * max(0, 1 - dt / (0.19 + 0.23 * u)) ** 3
                    ox = left + face.getlength(line[:j]) + face.getlength(letter) * 0.5
                    tile = glyph(letter, size, kind)
                    top = face.getbbox(letter)[1]
                    _, y0, _, y1 = face.getbbox(line)
                    put(
                        mask,
                        tile,
                        ox,
                        cy + dy + top - (y0 + y1) / 2 + tile.shape[0] / 2 - 5,
                    )
                continue
            scale = 1
            if effect == "push":
                scale = 1 + (0.09 if port else 0.22) * (dt / (b - a)) ** 2
            if effect == "lift":
                cy += 62 * max(0, 1 - dt / 0.31) ** 3
            if effect == "type":
                x = (
                    w / 2
                    - (
                        font(size, kind).getlength(copy)
                        - font(size, kind).getlength(line)
                    )
                    / 2
                )
            put(mask, glyph(line, size, kind), x, cy, scale)
        if effect == "mono":
            cv.dilate(mask, np.ones((3, 3), np.uint8), dst=mask)
        if alpha < 1:
            cv.convertScaleAbs(mask, mask, alpha=alpha)
        return
