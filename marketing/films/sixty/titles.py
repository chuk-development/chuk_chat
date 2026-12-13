"""English copy in musical time. The opening and closing marks have one shared axis."""

from functools import lru_cache
from pathlib import Path
import math
import cv2 as cv
import numpy as np
from PIL import Image, ImageFont, ImageDraw

ART = Path(__file__).parent / "art"
BEATS = [
    (3.24, 4.12, "What if", 168, "still"),
    (4.12, 4.64, "I", 198, "still"),
    (4.64, 5.16, "quit", 221, "drop"),
    (5.16, 6.36, "my job?", 214, "pull"),
    (6.36, 7.40, "And opened", 148, "slide"),
    (7.40, 8.28, "a", 204, "still"),
    (8.28, 9.96, "coffee", 216, "rise"),
    (9.96, 11.32, "shop?", 239, "pull"),
    (11.32, 12.32, "What if", 160, "still"),
    (12.32, 13.40, "I fail?", 197, "drop"),
    (13.40, 14.32, "What if", 160, "still"),
    (14.32, 15.28, "I", 190, "pull"),
    (15.28, 16.40, "don’t?", 238, "burst"),
    (16.40, 18.96, "$3 profit per cup.", 139, "price"),
    (18.96, 20.52, "25 days a month.", 127, "days"),
    (20.52, 22.04, "To make", 134, "still"),
    (22.04, 23.32, "$4,500/a month,", 125, "slide"),
    (23.32, 25.24, "how many cups/a day?", 130, "lift"),
    (34.92, 36.16, "Big plans", 165, "still"),
    (36.16, 38.20, "start in private.", 146, "still"),
]


@lru_cache(None)
def face(size, kind):
    path = {
        "serif": "Newsreader-Disp600.ttf",
        "mono": "LiberationMono-Regular.ttf",
        "sans": "InterVariable.ttf",
    }[kind]
    font = ImageFont.truetype(str(ART / path), size)
    if kind == "sans":
        font.set_variation_by_axes([32, 525])
    return font


@lru_cache(1024)
def glyph(line, size, kind="serif"):
    font = face(size, kind)
    x, y, r, b = font.getbbox(line)
    canvas = Image.new("L", (r - x + 10, b - y + 10))
    ImageDraw.Draw(canvas).text((5 - x, 5 - y), line, font=font, fill=255)
    return np.array(canvas.crop(canvas.getbbox()))


@lru_cache(None)
def asset(name, width):
    im = Image.open(ART / (name + ".png"))
    return np.array(
        im.resize(
            (width, round(width * im.height / im.width)), Image.Resampling.LANCZOS
        )
    )


def stamp(mask, tile, x, y, scale=1):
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


def signature(mask):
    h, w = mask.shape
    port = w < h
    sign = asset("logo", 166 if port else 156)
    name = asset("wordmark", 579 if port else 626)
    line = glyph("Private. Secure. Always.", 47 if port else 50, "mono")
    gaps = [42, 33]
    cursor = (h - sum(s.shape[0] for s in (sign, name, line)) - sum(gaps)) / 2
    for tile, space in zip((sign, name, line), [*gaps, 0]):
        stamp(mask, tile, w / 2, cursor + tile.shape[0] / 2)
        cursor += tile.shape[0] + space


def draw(mask, t):
    h, w = mask.shape
    port = w < h
    x, y = w / 2, h / 2
    if t < 3.24 or t >= 38.2:
        signature(mask)
        return
    if 25.24 <= t < 29.24:
        # Chuk's response arrives in the gap between the last two orchestral phrases.
        y = h * (0.68 if port else 0.5)
        if not port:
            x = w * 0.265
        stamp(mask, asset("logo", 78), x, y - 224)
        stamp(mask, asset("wordmark", 323), x, y - 143)
        stamp(mask, glyph("60 cups", 164), x, y)
        stamp(mask, glyph("a day.", 104), x, y + 135)
        return
    if 29.24 <= t < 34.92:
        # The first sixty orders, counted on a moving receipt roll.
        p = min(1, (t - 29.24) / 4.48)
        count = round(1 + 59 * (0.5 - 0.5 * math.cos(math.pi * p)))
        stamp(mask, glyph(f"No. {count:02d}", 117, "mono"), x, y)
        cv.dilate(mask, np.ones((3, 3), np.uint8), dst=mask)
        return
    for start, end, phrase, size, effect in BEATS:
        if not start <= t < end:
            continue
        dt = t - start
        p = dt / (end - start)
        if effect in ("price", "days"):
            price = effect == "price"
            top, below = ("$3", "profit per cup.") if price else ("25", "days a month.")
            stamp(mask, glyph(top, 227), x, y - 57)
            if dt > 0.32:
                stamp(
                    mask,
                    glyph(below, 93),
                    x,
                    y + 109 + 40 * max(0, 1 - (dt - 0.32) / 0.21) ** 3,
                )
            return
        if start == 36.16:
            y -= 55
            if dt >= 0.16:
                stamp(
                    mask,
                    glyph("AI chat with encrypted history.", 50, "sans"),
                    x,
                    y + 145,
                )
        lines = phrase.split("/")
        size = min(
            size,
            *[int(size * w * 0.805 / face(size, "serif").getlength(s)) for s in lines],
        )
        for i, line in enumerate(lines):
            cy = y + (i - (len(lines) - 1) / 2) * size * 1.03
            if effect == "lift" and i and dt < 0.56:
                continue
            if effect in ("drop", "rise"):
                font = face(size, "serif")
                left = x - font.getlength(line) / 2
                _, top, _, base = font.getbbox(line)
                for j, letter in enumerate(line):
                    if letter.isspace():
                        continue
                    u = j / len(line)
                    dy = (
                        h * 0.8 * max(0, 1 - (end - t) / (0.12 + 0.26 * u)) ** 2
                        if effect == "drop"
                        else size * 1.65 * max(0, 1 - dt / (0.13 + 0.39 * u)) ** 3
                    )
                    pos = left + font.getlength(line[:j]) + font.getlength(letter) * 0.5
                    tile = glyph(letter, size)
                    _, gy, _, gb = font.getbbox(letter)
                    stamp(mask, tile, pos, cy + dy + (gy + gb - top - base) / 2)
                continue
            scale = 1
            if effect == "pull":
                scale = 1 + (0.09 if port else 0.29) * p * p
            if effect == "burst":
                scale = 1 - (0.43 * max(0, 1 - dt / 0.27) ** 3)
            dx = -0.48 * w * max(0, 1 - dt / 0.175) ** 3 if effect == "slide" else 0
            stamp(mask, glyph(line, size), x + dx, cy, scale)
        return


def there(mask, t):
    """The first draft gathers momentum. Chuk's question stops it."""
    h, w = mask.shape
    x, y = w / 2, h / 2
    if t < 2.24 or t >= 16.96:
        signature(mask)
    elif t < 6.08:
        if t < 3.52:
            line, at = "I’m sorry", 2.24
        elif t < 4.8:
            line, at = "you felt", 3.52
        else:
            line, at = "that way.", 4.8
        scale = 1 + 0.09 * (t - at) ** 2
        tile = glyph(line, 186 if w < h else 216)
        if t >= 5.6:
            # Remove the last phrase from right to left, one character at a time.
            u = min(1, (6.08 - t) / 0.48)
            tile = tile.copy()
            tile[:, round(tile.shape[1] * u) :] = 0
        stamp(mask, tile, x, y, scale)
    elif t < 9.92:
        stamp(mask, asset("logo", 96), x, y - 231)
        stamp(mask, asset("wordmark", 334), x, y - 132)
        stamp(mask, glyph("What do you wish", 91 if w < h else 116), x, y + 30)
        if t >= 7.32:
            stamp(mask, glyph("you’d done?", 117), x, y + 169)
    elif t < 12:
        stamp(mask, glyph("I’m sorry.", 184), x, y)
    elif t < 14.08:
        stamp(mask, glyph("I should have", 136), x, y - 82)
        if t >= 12.76:
            stamp(mask, glyph("been there.", 151), x, y + 81)
    else:
        stamp(mask, glyph("Find the words", 123 if w < h else 146), x, y - 125)
        if t >= 14.68:
            stamp(mask, glyph("in private.", 152), x, y + 30)
        if t >= 14.92:
            stamp(
                mask, glyph("AI chat with encrypted history.", 50, "sans"), x, y + 215
            )
