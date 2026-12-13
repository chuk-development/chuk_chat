"""Composite titles over the graded plates and export silent picture masters."""

import subprocess as sp
import sys
import cv2 as cv
import numpy as np
from cut import CUT, FPS, FRAMES, ROOT, SHORT
from titles import draw, there

cv.setNumThreads(1)
w = int(sys.argv[1])
h = 1080 if w == 1920 else 1920
root = ROOT
target = root / str(w)
rng = np.random.default_rng(746)
noise = rng.normal(0, 2.25, (h + 72, w + 72)).astype(np.int16)
noise = cv.merge([noise] * 3)
mask = np.zeros((h, w), np.uint8)
frames = [round(c[0] * FPS) for c in CUT]
ink = np.array([234, 246, 255], np.float32)


def frame(n):
    t = n / FPS
    i = max(k for k, f in enumerate(frames) if f <= n)
    card = CUT[i][1] is None
    if card:
        img = np.empty((h, w, 3), np.uint8)
        img[:] = [101, 42, 33] if SHORT else [35, 53, 183]
    else:
        with (target / f"{i}.rgb").open("rb") as f:
            f.seek((n - frames[i]) * w * h * 3)
            img = np.fromfile(f, np.uint8, count=w * h * 3).reshape(h, w, 3)
    mask.fill(0)
    (there if SHORT else draw)(mask, t)
    x, y, b, d = cv.boundingRect(mask)
    if b and d:
        if not card:
            # Reduce exposure around the caption, leaving the edge lights intact.
            field = cv.resize(mask, (w // 16, h // 16), interpolation=cv.INTER_AREA)
            field = cv.dilate(field, np.ones((13, 19), np.uint8))
            field = cv.GaussianBlur(field, (31, 31), 7)
            factor = cv.resize(field, (w, h))
            img = cv.multiply(
                img, cv.merge([cv.subtract(231, factor // 2)] * 3), scale=1 / 255
            )
        region = img[y : y + d, x : x + b]
        a = mask[y : y + d, x : x + b, None].astype(np.float32) / 255
        region[:] = region * (1 - a) + a * ink
    if not SHORT and n in (322, 323):
        img = cv.convertScaleAbs(img, alpha=1.09, beta=53 if n == 322 else 16)
    u, v = rng.integers(0, 72, 2)
    return cv.add(img, noise[v : v + h, u : u + w], dtype=cv.CV_8U)


def sheet():
    samples = [
        0.8,
        3.8,
        4.4,
        4.88,
        5.9,
        6.85,
        7.88,
        8.94,
        9.52,
        10.55,
        11.86,
        12.85,
        13.83,
        14.95,
        15.79,
        17.1,
        18.42,
        19.65,
        21.15,
        22.69,
        24.32,
        26.8,
        29.48,
        30.68,
        32.14,
        33.2,
        33.95,
        34.8,
        35.6,
        36.98,
        38.94,
        40.5,
    ]
    if SHORT:
        samples = [
            0.8,
            2.65,
            3.98,
            4.48,
            5.51,
            6.45,
            7.92,
            8.52,
            9.64,
            10.6,
            11.7,
            12.67,
            13.85,
            14.95,
            16.76,
            18.64,
        ]
    shape = (384, 216) if w > h else (189, 336)
    cols = 4 if w > h else 8
    thumbs = [
        cv.resize(frame(round(t * FPS)), shape, interpolation=cv.INTER_AREA)
        for t in samples
    ]
    cv.imwrite(
        str(root / f"proof{w}.jpg"),
        np.vstack(
            [np.hstack(thumbs[i : i + cols]) for i in range(0, len(samples), cols)]
        ),
    )


def render():
    cmd = [
        "ffmpeg",
        "-v",
        "error",
        "-y",
        "-f",
        "rawvideo",
        "-s",
        f"{w}x{h}",
        "-pix_fmt",
        "bgr24",
        "-r",
        "25",
        "-i",
        "-",
        "-an",
        "-vf",
        "scale=out_color_matrix=bt709,format=yuv420p",
        "-filter_threads",
        "2",
        "-c:v",
        "libx264",
        "-preset",
        "fast",
        "-crf",
        "16",
        "-threads",
        "4",
        "-maxrate",
        "12M",
        "-bufsize",
        "24M",
        "-color_primaries",
        "bt709",
        "-color_trc",
        "bt709",
        "-colorspace",
        "bt709",
        "-movflags",
        "+faststart",
        str(root / f"picture-{w}x{h}.mp4"),
    ]
    with sp.Popen(cmd, stdin=sp.PIPE) as encoder:
        for i in range(FRAMES):
            encoder.stdin.write(frame(i))
            if i % 100 == 0:
                print(i, flush=True)
        encoder.stdin.close()
        if encoder.wait():
            raise RuntimeError("encode failed")


if __name__ == "__main__":
    sheet() if "--proof" in sys.argv else render()
