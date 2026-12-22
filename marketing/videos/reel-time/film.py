"""Assemble "The X": 591 frames, hard cuts, one registered close button.

    python3 film.py wide|tall [frame ...]     stills to _scratch/time/work/s_*
    python3 film.py wide|tall                 the film, without sound

Inputs: app_plates.dart (the real app), header.py (the real GTK title bar),
plates.html (the hostile world), own.html (our type), brand.py, halftone.py.
"""
import subprocess as sp
import sys
from functools import lru_cache
from pathlib import Path

import cv2
import numpy as np
from playwright.sync_api import sync_playwright

here = Path(__file__).resolve().parent
work = here.parents[2] / "_scratch/time/work"
fmt = sys.argv[1]
tall = fmt == "tall"
W, H = (1080, 1920) if tall else (1920, 1080)
CX, CY = W // 2, H // 2
N, X = 591, 72  # frames; the X is 8 px in the app's title bar, drawn at 9x
INK, PAPER = (0x14, 0x14, 0x15), (0xF7, 0xF7, 0xF4)

# --- the cut -------------------------------------------------------------
# first frame -> (plate, state, colour of the X, barrel, light fall-off)
THIEVES = {
    83: (0, 0, "#111111", 0.02, 0.0),
    85: (1, 0, "#ffffff", 0.05, 0.0),
    87: (2, 0, "#ffffff", 0.07, 0.35),
    90: (3, 0, "#fff3c4", 0.03, 0.0),
    93: (4, 0, "#000000", 0.10, 0.15),
    97: (5, 0, "#7b1e2b", 0.02, 0.0),
    102: (6, 0, "#ffd400", 0.06, 0.0),
    107: (7, 0, "#0c1230", 0.03, 0.0),
    111: (7, 1, "#0c1230", 0.03, 0.0),
    115: (8, 0, "#000000", 0.05, 0.0),
    120: (9, 0, "#c8ff00", 0.07, 0.0),
    129: (10, 0, "#dfeaff", 0.17, 0.55),
}
FIELD = 143  # nothing left but X
WORDS = [(148, 0), (157, 1), (163, 2), (172, 3)]
AI = [(181, 0), (185, 1), (189, 2)]
NEITHER, PROMPT, SEND, WINDOW, MACRO = 194, 222, 295, 425, 443
ASKS = {376: False, 397: True, 411: False}  # frame -> dark theme
HOVER, PRESS, GONE, LINE2, END = 447, 451, 453, 485, 517
LIGHT_LOOKS = [(227, 230), (236, 239), (249, 253), (263, 267), (268, 276)]


def hexrgb(h):
    return tuple(int(h[i : i + 2], 16) for i in (1, 3, 5))


def rgb(path, alpha=False):
    im = cv2.imread(str(path), cv2.IMREAD_UNCHANGED)
    if im is None:
        raise FileNotFoundError(path)
    if im.shape[2] == 3:
        im = np.dstack([im, np.full(im.shape[:2], 255, np.uint8)])
    im = cv2.cvtColor(im, cv2.COLOR_BGRA2RGBA)
    return im if alpha else im[..., :3]


def flat(c):
    return np.full((H, W, 3), c, np.uint8)


def over(base, im, x, y):
    """Straight alpha over, clipped, integer position."""
    h, w = im.shape[:2]
    x0, y0, x1, y1 = max(0, x), max(0, y), min(W, x + w), min(H, y + h)
    if x0 >= x1 or y0 >= y1:
        return base
    s = im[y0 - y : y1 - y, x0 - x : x1 - x].astype(np.float32)
    a = s[..., 3:] / 255
    base[y0:y1, x0:x1] = (base[y0:y1, x0:x1] * (1 - a) + s[..., :3] * a + 0.5).astype(np.uint8)
    return base


def scaled(im, k):
    a = im.astype(np.float32)
    a[..., :3] *= a[..., 3:] / 255
    a = cv2.resize(a, (round(im.shape[1] * k), round(im.shape[0] * k)), interpolation=cv2.INTER_AREA)
    a[..., :3] /= np.maximum(a[..., 3:] / 255, 1e-4)
    return np.clip(a + 0.5, 0, 255).astype(np.uint8)


def round_top(im, r):
    h, w = im.shape[:2]
    s = 4
    m = np.zeros((r * s, w), np.uint8)
    m = np.full((r * s, r * s), 0, np.uint8)
    cv2.circle(m, (r * s, r * s), r * s, 255, -1, cv2.LINE_AA)
    m = cv2.resize(m, (r, r), interpolation=cv2.INTER_AREA)
    im = im.copy()
    im[:r, :r, 3] = np.minimum(im[:r, :r, 3], m)
    im[:r, -r:, 3] = np.minimum(im[:r, -r:, 3], m[:, ::-1])
    return im


# --- pictures from HTML ---------------------------------------------------
class Pages:
    def __init__(self, browser):
        self.b, self.cache = browser, {}

    def get(self, page, w, h, **q):
        key = (page, w, h, *sorted(q.items()))
        if key not in self.cache:
            p = self.b.new_page(viewport={"width": w, "height": h})
            p.on("pageerror", lambda e: print("PAGE", e))
            query = "&".join(f"{a}={b}" for a, b in {"fmt": fmt, **q}.items())
            p.goto(f"{(here / page).as_uri()}?{query}")
            p.evaluate("window.ready || document.fonts.ready")
            p.wait_for_timeout(150)
            raw = np.frombuffer(p.screenshot(type="png"), np.uint8)
            p.close()
            self.cache[key] = cv2.cvtColor(cv2.imdecode(raw, cv2.IMREAD_COLOR), cv2.COLOR_BGR2RGB)
        return self.cache[key]


def lens(im, k, shade):
    """Barrel around the centre, so the X never moves. Hostile plates only."""
    h, w = im.shape[:2]
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    u, v = (x - CX + 0.5) / CX, (y - CY + 0.5) / CY
    r2 = (u * u + v * v) / 2
    g = (1 + k * r2)
    out = cv2.remap(im, u * g * CX + w / 2 - 0.5, v * g * CY + h / 2 - 0.5, cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)
    if shade:
        out = np.clip(out * (1 - shade * np.clip(r2, 0, 1) ** 1.5)[..., None], 0, 255).astype(np.uint8)
    return out


def glyph(browser):
    """window-close-symbolic, the icon in the app's own title bar."""
    svg = Path("/usr/share/icons/Adwaita/symbolic/ui/window-close-symbolic.svg").read_text()
    d = svg.split('d="')[1].split('"')[0]
    p = browser.new_page(viewport={"width": X * 4, "height": X * 4})
    p.set_content(f'<body style="margin:0;background:#fff"><svg style="display:block" width="{X*4}" height="{X*4}" viewBox="4 4 8 8"><path d="{d}"/></svg>')
    a = cv2.imdecode(np.frombuffer(p.screenshot(), np.uint8), cv2.IMREAD_GRAYSCALE)
    p.close()
    return cv2.resize(255 - a, (X, X), interpolation=cv2.INTER_AREA)


class Film:
    def __init__(self, browser):
        self.p = Pages(browser)
        self.x = glyph(browser)
        self.title = {s: rgb(work / f"bar_{360 if tall else 900}_{s}.png", True) for s in ("idle", "hover", "press")}

    def own(self, k, s=0):
        return self.p.get("own.html", W, H, k=k, s=s).copy()

    def put_x(self, im, colour, cx=CX, cy=CY):
        g = np.dstack([np.full((X, X), c, np.uint8) for c in hexrgb(colour)] + [self.x])
        return over(im, g, cx - X // 2, cy - X // 2)

    @lru_cache(maxsize=None)
    def macro(self, state):
        """The window's corner at 9x, its close button on the X."""
        im = flat(PAPER)
        bar = self.title[state]
        # The glyph sits 22 px from the right and 22 px from the top.
        right = 220 * 9
        crop = round_top(bar[:, -right:], 72)
        x, y = CX - (right - 22 * 9), CY - 22 * 9
        over(im, crop, x, y)
        corner = rgb(work / fmt / "corner.png", True)
        return over(im, corner, x, y + bar.shape[0])

    @lru_cache(maxsize=None)
    def window(self):
        im = flat(PAPER)
        body = rgb(work / fmt / "window.png", True)
        z = 2.62 if tall else 1.78
        whole = np.vstack([scaled(self.title["idle"], 4 / 9)[:, : body.shape[1]], body])
        s = round_top(scaled(whole, z / 4), round(8 * z))
        return over(im, s, (W - s.shape[1]) // 2, (H - s.shape[0]) // 2)

    @lru_cache(maxsize=None)
    def field(self):
        im = flat((255, 255, 255))
        d = 168
        for j in range(-6, 7):
            for i in range(-6, 7):
                self.put_x(im, "#000000", CX + i * d, CY + j * d)
        return im

    def crumble(self, n):
        """79-82: the X breaks into cells and falls back into place."""
        im = flat((0, 0, 0))
        if n < 79:
            return self.put_x(im, "#e4e6e7")
        pose = (n - 79) // 2
        c = [12, 9][pose]
        small = cv2.resize(self.x, (X // c, X // c), interpolation=cv2.INTER_AREA) > 90
        rng = np.random.default_rng(40 + pose)
        for y, x in np.argwhere(small):
            k = rng.random()
            dx = int(rng.choice([-3, -2, -1, 1, 2, 3])) * c * (k < [0.62, 0.3][pose])
            dy = int(rng.choice([-1, 0, 1])) * c * (k < [0.4, 0.2][pose])
            a, b = CX - X // 2 + x * c + dx, CY - X // 2 + y * c + dy
            im[b + 1 : b + c - 1, a + 1 : a + c - 1] = (0xE4, 0xE6, 0xE7)
        return im

    def cursor(self, im, x, y, k):
        pts = np.array([(0, 0), (0, 17), (4.1, 13.2), (6.9, 19.6), (9.7, 18.4), (6.9, 12.1), (12.4, 12.1)]) * k
        s, pad = 4, 12
        size = int(22 * k) + 2 * pad
        m = np.zeros((size * s, size * s), np.uint8)
        q = np.round((pts + pad) * s).astype(np.int32)
        cv2.polylines(m, [q], True, 255, round(3.2 * k * 0.55 * s), cv2.LINE_AA)
        cv2.fillPoly(m, [q], 255, cv2.LINE_AA)
        inner = np.zeros_like(m)
        cv2.fillPoly(inner, [q], 255, cv2.LINE_AA)
        m, inner = (cv2.resize(v, (size, size), interpolation=cv2.INTER_AREA) for v in (m, inner))
        c = np.dstack([255 - inner, 255 - inner, 255 - inner, m])
        return over(im, c, round(x) - pad, round(y) - pad)

    @lru_cache(maxsize=None)
    def thief(self, start):
        plate, state, colour, k, shade = THIEVES[start]
        w, h = (round(v * 1.2 / 2) * 2 for v in (W, H))
        return self.put_x(lens(self.p.get("plates.html", w, h, p=plate, s=state), k, shade), colour)

    def at(self, n):
        if n < 76:
            return self.own("hook", 0 if n < 11 else 1 if n < 22 else 2)
        if n < 83:
            return self.crumble(n)
        if n < FIELD:
            return self.thief(max(k for k in THIEVES if k <= n))
        if n < 148:
            return self.field()
        if n < 181:
            return self.put_x(self.own("words", max(s for f, s in WORDS if f <= n)), "#ffffff")
        if n < NEITHER:
            return self.put_x(self.own("ai", max(s for f, s in AI if f <= n)), "#ffffff")
        if n < PROMPT:
            return self.own("neither")
        if n < SEND:
            f = n
            while not (work / fmt / f"prompt_{f}.png").exists():
                f -= 1
            light = any(a <= n <= b for a, b in LIGHT_LOOKS)
            return over(flat(INK if light else PAPER), rgb(work / fmt / f"prompt_{f}.png", True), 0, 0)
        if n < min(ASKS):
            return over(flat(PAPER if tall else INK), rgb(work / fmt / f"answer_{n}.png", True), 0, 0)
        if n < WINDOW:
            a = max(k for k in ASKS if k <= n)
            im = rgb(work / fmt / f"ask_{a}.png", True)
            # Wide is a close-up: the field is the look's own background.
            ground = (PAPER if ASKS[a] else INK) if tall else im[H - 8, W // 2, :3]
            return over(flat(ground), im, 0, 0)
        if n < MACRO:
            return self.window()
        if n < GONE:
            state = "idle" if n < HOVER else "hover" if n < PRESS else "press"
            t = min(1, (n - MACRO + 1) / 5)
            e = 1 - (1 - t) ** 3
            return self.cursor(self.macro(state).copy(), CX + 30 + 420 * (1 - e), CY + 34 + 380 * (1 - e), 5.2 if n < PRESS else 4.8)
        if n < 457:
            return flat(PAPER)
        if n < END:
            return self.own("evening", int(n >= LINE2))
        return self.own("end", 0 if n < 527 else 1 if n < 531 else 2)


with sync_playwright() as pw:
    browser = pw.chromium.launch(args=["--allow-file-access-from-files", "--force-color-profile=srgb"])
    film = Film(browser)
    if len(sys.argv) > 2:
        out = work / f"s_{fmt}"
        out.mkdir(exist_ok=True)
        for n in map(int, sys.argv[2:]):
            cv2.imwrite(str(out / f"{n:03}.png"), cv2.cvtColor(film.at(n), cv2.COLOR_RGB2BGR))
    else:
        cmd = (
            f"ffmpeg -v error -y -f rawvideo -pix_fmt rgb24 -r 30 -s {W}x{H} -i - "
            "-vf scale=in_range=full:out_range=tv:out_color_matrix=bt709:flags=accurate_rnd+full_chroma_int,format=yuv420p "
            "-colorspace bt709 -color_trc bt709 -color_primaries bt709 -color_range tv "
            f"-c:v libx264 -profile:v high -threads 4 -preset slow -crf 14 -g 30 {work}/{fmt}.mp4"
        )
        with sp.Popen(cmd.split(), stdin=sp.PIPE) as enc:
            for n in range(N):
                enc.stdin.write(np.ascontiguousarray(film.at(n)).tobytes())
            enc.stdin.close()
            if enc.wait():
                raise SystemExit("encode failed")
    browser.close()
