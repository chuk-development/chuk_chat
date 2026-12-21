"""Frame-locked 120 BPM edit. Run inside the staged boss directory."""

from functools import lru_cache
import math
import subprocess as sp
import sys
import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont

cv2.setNumThreads(2)
vertical = "vertical" in sys.argv
proof = "proof" in sys.argv
W, H = (1080, 1920) if vertical else (1920, 1080)
stem = "vertical" if vertical else "wide"
paper = (240, 235, 219)
ink = (20, 21, 21)
red = (205, 44, 25)
white = (255, 251, 240)
rng = np.random.default_rng(863)
# Film grain, paper fibres and photocopier streaks.
grain = rng.normal(0, 4, (H, W)).astype(np.int16)
fibres = cv2.resize(
    rng.normal(0, 2, (H // 7, W // 7)).astype(np.float32), (W, H)
).astype(np.int16)
noise = (grain + fibres + rng.normal(0, 1.3, (1, W))).astype(np.int16)
stock = Image.fromarray(np.uint8(np.clip(np.int16(paper) + noise[:, :, None], 0, 255)))
dark = Image.fromarray(
    np.uint8(np.clip(np.int16(ink) + grain[:, :, None] // 3, 0, 255))
)
# Times are frame numbers at 30 fps. Use native frame cadence for the clock.
cuts = [
    (0, 45, 2450251, 2.1, 0.52),
    (45, 75, 11730362, 0.35, 0.4),
    (120, 150, 856199, 0.55, 0.49),
    (240, 300, 7437432, 2.1, 0.65),
    (360, 465, 7618555, 3.8, 0.33),
]


def read_clip(key, offset):
    n, end, asset, start, x = key
    vf = f"scale={W}:{H}:force_original_aspect_ratio=increase:flags=lanczos,crop={W}:{H}:(iw-ow)*{x}:(ih-oh)/2"
    return sp.Popen(
        [
            "ffmpeg",
            "-loglevel",
            "error",
            "-ss",
            str(start + offset / (25 if asset == 856199 else 30)),
            "-threads",
            "3",
            "-i",
            f"../tick/{asset}.mp4",
            "-frames:v",
            str(1 if proof else end - n - offset),
            "-an",
            "-vf",
            vf,
            "-pix_fmt",
            "rgb24",
            "-f",
            "rawvideo",
            "-",
        ],
        stdout=sp.PIPE,
    )


@lru_cache(None)
def font(size, face):
    f = ImageFont.truetype(
        "art/"
        + {
            "serif": "Newsreader-Disp600",
            "mono": "LiberationMono-Regular",
            "sans": "InterVariable",
        }[face]
        + ".ttf",
        size,
    )
    if face == "sans":
        f.set_variation_by_axes([32, 680])
    return f


def clamp(x):
    return max(0, min(1, x))


def ease(x):
    return 1 - (1 - clamp(x)) ** 4


def write(s, y, size, color=ink, face="serif", x=0.5, align="center", limit=0.87):
    size = int(size)
    f = font(size, face)
    if f.getlength(s) > W * limit:
        f = font(int(size * W * limit / f.getlength(s)), face)
    left_edge, u, r, b = f.getbbox(s)
    left = int(W * x - (r - left_edge) / 2) if align == "center" else int(W * x)
    top = int(H * y - (b - u) / 2)
    d.text((left - left_edge, top - u), s, font=f, fill=color)
    return left, top, r - left_edge, b - u


def mark(name, y, width, color):
    mask = Image.open("art/" + name + ".png")
    mask = mask.resize(
        (width, round(width * mask.height / mask.width)), Image.Resampling.LANCZOS
    )
    im.paste(
        color,
        (
            (W - width) // 2,
            int(H * y - mask.height / 2),
            (W - width) // 2 + width,
            int(H * y - mask.height / 2) + mask.height,
        ),
        mask,
    )


def circle(box, p):
    x, y, w, h = box
    pts = []
    for a in np.linspace(-1.28, -1.28 + 6.6 * clamp(p), 120):
        xx = 0.57 * w * math.cos(a)
        pts.append(
            (
                x + w / 2 + xx,
                y + h / 2 + 0.92 * h * math.sin(a) - 0.068 * xx + 2 * math.cos(9 * a),
            )
        )
    d.line(pts, fill=red, width=8, joint="curve")


def header(label, number):
    a = 0.105 if vertical else 0.092
    write("CHUK CHAT   /   " + label, a, 25, ink, "mono", 0.085, "left")
    write(number, a, 25, ink, "mono", 0.883)
    d.line((0.085 * W, H * a + 34, 0.915 * W, H * a + 34), fill=ink, width=2)


def redact(row, x1, x2, p=1, color=ink):
    if p <= 0:
        return
    x = x1 * W
    y = row * H
    w = (x2 - x1) * W * clamp(p)
    for i in range(3):
        d.line(
            (x + i * 3, y + i * 7, x + w - i * 4, y + i * 7 - 3 + i),
            fill=color,
            width=19,
        )


def scene(n, raw):
    global im, d
    if raw is not None:
        a = np.frombuffer(raw, np.uint8).reshape((H, W, 3))
        # Tonal separation for type. Keep daylight warm after the change of job.
        strength = 0.61 if n >= 360 else 0.45
        if n < 45:
            strength = 0.55
        lut = np.uint8(np.clip(np.arange(256) * strength + 4, 0, 255))
        a = cv2.LUT(a, lut)
        im = Image.fromarray(a)
    elif n >= 540:
        im = dark.copy()
    else:
        im = stock.copy()
    d = ImageDraw.Draw(im)
    if n < 45:
        p = ease(n / 8)
        write("Nothing", 0.425 if vertical else 0.403, 206 + 15 * p, white)
        box = write("to hide?", 0.54 if vertical else 0.593, 217 + 15 * p, white)
        if n > 14:
            x, y, w, h = box
            d.line(
                (x, y + h + 16, x + w * ease((n - 14) / 9), y + h + 8),
                fill=(255, 79, 51),
                width=10,
            )
    elif n < 75:
        write("Send your", 0.445 if vertical else 0.414, 153, white)
        write("AI chats", 0.538 if vertical else 0.572, 187, white)
    elif n < 120:
        header("AI HISTORY", "01 / 03")
        redact(0.22, 0.085, 0.38)
        redact(0.22, 0.403, 0.85)
        redact(0.27, 0.085, 0.67)
        box = write("to your boss.", 0.487, 212)
        circle((box[0] + box[2] * 0.584, box[1], box[2] * 0.388, box[3]), (n - 77) / 9)
        redact(0.72, 0.085, 0.42)
        redact(0.72, 0.44, 0.915)
        redact(0.77, 0.085, 0.53)
        redact(0.77, 0.55, 0.74)
        write("CONFIDENTIAL", 0.875, 32, red, "mono")
    elif n < 150:
        write("Even this one?", 0.49, 157, white)
    elif n < 240:
        header("PRIVATE DRAFT", "02 / 03")
        redact(0.208, 0.085, 0.75)
        redact(0.208, 0.77, 0.915)
        redact(0.254, 0.085, 0.45)
        for i, s in enumerate(
            ["Find me the same job", "at another company", "for $20,000 more."]
        ):
            if n < 150 + 15 * i:
                continue
            y = 0.38 + 0.09 * i if vertical else 0.373 + 0.128 * i
            box = write(
                s,
                y,
                111 if vertical else 131,
                red if i == 2 else ink,
                "serif",
                0.084,
                "left",
                0.831,
            )
            if i == 2 and n >= 195:
                x, y, w, h = box
                d.line(
                    (x, y + h + 18, x + w * ease((n - 195) / 11), y + h + 10),
                    fill=red,
                    width=7,
                )
        redact(0.77, 0.085, 0.63)
        redact(0.77, 0.65, 0.901)
        redact(0.816, 0.085, 0.39)
    elif n < 300:
        write("My Chuk Chat", 0.42 if vertical else 0.387, 120, white)
        write("Sidekick", 0.501 if vertical else 0.525, 176, white)
        if n >= 255:
            write("searched job listings.", 0.592 if vertical else 0.678, 97, white)
    elif n < 360:
        header("SIDEKICK   /   SHORTLIST", "03 / 03")
        write("Three matches.", 0.235, 122)
        for i, s in enumerate(["$96,000", "$98,500", "$102,000"]):
            if n < 300 + 15 * i:
                continue
            y = 0.37 + i * (0.129 if vertical else 0.152)
            d.line((0.085 * W, y * H - 58, 0.915 * W, y * H - 58), fill=ink, width=2)
            write("0" + str(i + 1), y, 36, ink, "mono", 0.115)
            redact(y - 0.005, 0.17, 0.415 if vertical else 0.49)
            box = write(s, y, 101, ink, "sans", 0.696, limit=0.398)
            if i == 2:
                circle(box, (n - 333) / 10)
        write("Illustrative results", 0.876, 32, ink, "mono")
    elif n < 465:
        if n < 405:
            write("I told my boss.", 0.49, 169, white)
        else:
            write("When I gave", 0.43 if vertical else 0.418, 161, white)
            write("notice.", 0.54 if vertical else 0.597, 213, white)
    elif n < 540:
        for i, s in enumerate(
            ["Chuk Chat encrypts", "chats on your device", "before cloud storage."]
        ):
            y = (0.396 + i * 0.084) if vertical else (0.372 + i * 0.131)
            box = write(s, y, 122, ink)
            x, top, w, h = box
            p = 1 - ease((n - 465 - i * 3) / 12)
            if p > 0:
                d.rectangle((x - 8, top - 5, x + w * p + 9, top + h + 6), fill=ink)
    else:
        mark("logo", 0.391 if vertical else 0.326, 175 if vertical else 165, white)
        mark("wordmark", 0.5, 575, white)
        write(
            "Private. Secure. Always.", 0.572 if vertical else 0.616, 44, paper, "sans"
        )
    # A short lens push on each page. Keep all copy inside both crops.
    if raw is None and n < 465:
        start = 75 if n < 120 else 150 if n < 240 else 300
        age = n - start
        z = 1.0 + 0.022 * (1 - ease(age / 7)) + 0.00046 * age
        matrix = cv2.getRotationMatrix2D((W / 2, H / 2), 0.38 * math.sin(age / 18), z)
        im = Image.fromarray(
            cv2.warpAffine(
                np.asarray(im), matrix, (W, H), borderMode=cv2.BORDER_REPLICATE
            )
        )
    return im


if proof:
    nums = [8, 42, 55, 89, 130, 213, 270, 344, 383, 428, 505, 565]
    w, h = (216, 384) if vertical else (416, 234)
    sheet = Image.new("RGB", (4 * w, 3 * h))
    for j, n in enumerate(nums):
        clip = next((k for k in cuts if k[0] <= n < k[1]), None)
        data = None
        if clip:
            with read_clip(clip, n - clip[0]) as proc:
                data = proc.communicate()[0][: W * H * 3]
        sheet.paste(
            scene(n, data).resize((w, h), Image.Resampling.LANCZOS),
            (j % 4 * w, j // 4 * h),
        )
    sheet.save(stem + ".jpg", quality=93)
else:
    cmd = f"ffmpeg -v error -y -f rawvideo -pix_fmt rgb24 -s {W}x{H} -r 30 -i - -vf scale=out_color_matrix=bt709,format=yuv420p -colorspace bt709 -color_trc bt709 -color_primaries bt709 -c:v libx264 -preset fast -crf 15 -threads 5 {stem}.mp4"
    with sp.Popen(cmd.split(), stdin=sp.PIPE) as encoder:
        for n in range(600):
            key = next((k for k in cuts if k[0] <= n < k[1]), None)
            if key and n == key[0]:
                src = read_clip(key, 0)
            raw = src.stdout.read(W * H * 3) if key else None
            encoder.stdin.write(scene(n, raw).tobytes())
            if key and n + 1 == key[1] and src.wait():
                raise RuntimeError("Source decode failed")
        encoder.stdin.close()
        if encoder.wait():
            raise RuntimeError("Encoder failed")
