"""Measure the two finished films: cuts, X registration, holds, audio sync."""

import json
import subprocess as sp
from pathlib import Path

import cv2
import numpy as np
from scipy import signal

repo = Path(__file__).resolve().parents[3]
t = repo / "_scratch/time"
films = ("1_close-this-app_quer", "2_close-this-app_hochformat")
rate = 44100
holds = {23: 75, 195: 221, 342: 375, 377: 396, 398: 410, 412: 424, 426: 442, 531: 590}
with_x = (77, 85, 93, 102, 115, 129, 143, 163, 189, 445)


def sound(p):
    raw = sp.check_output(
        ["ffmpeg", "-v", "error", "-i", str(p)] + f"-ac 1 -ar {rate} -f f32le -".split()
    )
    return np.frombuffer(raw, "<f4").astype(float)


mist = json.loads((t / "analyse/cuts.json").read_text())["mist"]["onsets_s"]
attacks = np.array([(z if isinstance(z, float) else z["time_s"]) - 4.077462 for z in mist]) * 30
source = sound(repo / "marketing/videos/reel-mist/mix.m4a")[179816:]
bad = []
for f in films:
    c = cv2.VideoCapture(str(t / "ansehen" / f"{f}.mp4"))
    n, last, cuts, start, still, shapes = 0, None, [], {}, [], {}
    while True:
        ok, im = c.read()
        if not ok:
            break
        small = cv2.resize(im, None, fx=0.125, fy=0.125, interpolation=cv2.INTER_AREA).astype(int)
        if last is not None and np.abs(small - last).mean() > 2:
            cuts.append(n)
        last = small
        if n in holds:
            start[holds[n]] = im.astype(int)
        if n in start:
            still.append((n, round(float(np.abs(im - start[n]).mean()), 3)))
        if n in with_x:
            h, w = im.shape[:2]
            g = cv2.cvtColor(im[h // 2 - 30 : h // 2 + 30, w // 2 - 30 : w // 2 + 30], cv2.COLOR_BGR2GRAY)
            on = np.abs(g.astype(int) - int(g[30, 30])) < 60
            ys, xs = np.nonzero(on)
            shapes[n] = (round(float(xs.mean()) - 29.5, 1), round(float(ys.mean()) - 29.5, 1))
        n += 1
    hard = [k for k in cuts if not 295 < k < 305 and k != 338]
    run = [k for k in hard if 83 < k < 143]  # the flips count their own rhythm
    off = [(k, round(float(attacks[np.abs(attacks - k).argmin()] - k), 1)) for k in hard]
    print(f, n, "frames,", len(hard), "cuts")
    late = [o for o in off if abs(o[1]) > 1]
    print("  over 1 frame from an attack, inside the flip run:", [o for o in late if o[0] in run])
    print("  over 1 frame from an attack, elsewhere:", [o for o in late if o[0] not in run])
    bad += [o for o in late if o[0] not in run]
    print("  X centre error px:", shapes)
    bad += [v for v in shapes.values() if max(map(abs, v)) > 0.5] + [v for v in still if v[1] > 0.5]
    print("  mean change across holds:", still)
    x = sound(t / "ansehen" / f"{f}.mp4")
    for at in (3, 17.6):
        a = x[int(at * rate) : int((at + 1.2) * rate)]
        b = source[int((at - 0.05) * rate) : int((at + 1.25) * rate)]
        lag = signal.correlate(b, a, "valid", method="fft").argmax() / rate - 0.05
        print(f"  audio offset at {at} s: {lag * 1000:.2f} ms")
        bad += [lag] if abs(lag) > 0.005 else []
    bad += [n] if n != 591 else []
print("GREEN" if not bad else f"RED {bad}")
raise SystemExit(bool(bad))
