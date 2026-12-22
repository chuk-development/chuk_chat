"""Dot screens of the archive frames. Sources and licences: SOURCES.md."""
import sys
from pathlib import Path

import cv2
import numpy as np

work = Path(__file__).resolve().parents[3] / "_scratch/time/work"
out = work / "dots"
out.mkdir(parents=True, exist_ok=True)


def load(name):
    return cv2.imread(str(work / "frames" / f"{name}.png"), cv2.IMREAD_GRAYSCALE)


def screen(name, a, w, h, pitch, angle=45, gamma=1.0, light=False):
    """Black dots on transparent. light: the dots stand for the highlights."""
    a = a.astype(np.float32) / 255
    lo, hi = np.percentile(a, (3, 97))
    a = np.clip((a - lo) / (hi - lo), 0, 1) ** gamma
    if light:
        a = 1 - a
    s = 2
    a = cv2.GaussianBlur(cv2.resize(a, (w * s, h * s), interpolation=cv2.INTER_CUBIC), (0, 0), pitch * s * 0.25)
    yy, xx = np.mgrid[0 : h * s, 0 : w * s].astype(np.float32)
    r, p = np.deg2rad(angle), pitch * s
    u, v = (xx * np.cos(r) + yy * np.sin(r)) / p, (yy * np.cos(r) - xx * np.sin(r)) / p
    cell = (np.cos(2 * np.pi * u) + np.cos(2 * np.pi * v)) / 4 + 0.5
    ink = cv2.resize(np.clip((cell - a) * 14 + 0.5, 0, 1), (w, h), interpolation=cv2.INTER_AREA)
    im = np.zeros((h, w, 4), np.uint8)
    im[..., 3] = (ink * 255).astype(np.uint8)
    cv2.imwrite(str(out / f"{name}.png"), im)


# The clock: find the dial, put its hub on the centre of the frame.
for i in range(4):
    a = load(f"clock{i}")
    b = cv2.medianBlur(a, 7)
    c = cv2.HoughCircles(b, cv2.HOUGH_GRADIENT, 1.5, 400, param1=80, param2=40, minRadius=170, maxRadius=225)
    x, y, r = c[0][0]
    print(f"clock{i} hub {x:.0f},{y:.0f} radius {r:.0f}")
    for fmt, (w, h, size) in {"wide": (1920, 1080, 505), "tall": (1080, 1920, 500)}.items():
        k = size / r
        m = np.float32([[k, 0, w / 2 - x * k], [0, k, h / 2 - y * k]])
        big = cv2.warpAffine(a, m, (w, h), flags=cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)
        # Only the dial. What the film shows behind it would be noise.
        yy, xx = np.mgrid[0:h, 0:w]
        dial = np.clip(size * 0.985 - np.hypot(xx - w / 2, yy - h / 2), 0, 1)
        big = (big * dial).astype(np.uint8)
        screen(f"clock{i}_{fmt}", big, w, h, 11, gamma=1.15, light=True)

if "clock" in sys.argv:
    raise SystemExit
crowd = load("crowd")[8:472, 20:620]
screen("crowd", crowd, 2600, 2010, 15, gamma=0.8, light=True)
for name in ("gear", "balance", "bench", "radio", "riders", "driver", "readers", "pocket", "jewels", "stage"):
    a = load(name)[10:470, 90:550]
    screen(f"t_{name}", a, 640, 640, 11, angle=20 + 13 * (len(name) % 5))
