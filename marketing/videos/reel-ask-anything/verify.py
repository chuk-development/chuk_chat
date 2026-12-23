"""Measure the two finished films: length, cuts on the music, sound sync."""

import json
import subprocess as sp
from pathlib import Path

import cv2
import numpy as np
from scipy import signal

repo = Path(__file__).resolve().parents[3]
rate = 44100
CUTS = [83, 92, 129, 143, 157, 176, 189, 203, 222, 227, 231, 236, 240, 245, 249, 295, 309,
        323, 337, 369, 397, 425, 443, 471, 485, 498, 517, 527, 531]


def sound(p):
    raw = sp.check_output(["ffmpeg", "-v", "error", "-i", str(p)] + f"-ac 1 -ar {rate} -f f32le -".split())
    return np.frombuffer(raw, "<f4").astype(float)


mist = json.loads((repo / "_scratch/time/analyse/cuts.json").read_text())["mist"]["onsets_s"]
attacks = np.array([(z if isinstance(z, float) else z["time_s"]) - 4.077462 for z in mist]) * 30
source = sound(repo / "marketing/videos/reel-mist/mix.m4a")[179816:]
bad = [(k, round(float(d), 1)) for k in CUTS if abs(d := attacks[np.abs(attacks - k).argmin()] - k) > 1.1]
print("planned cuts more than 1.1 frames from an attack:", bad)
for p in sorted((repo / "_scratch/ask/ansehen").glob("*.mp4")):
    c, n, last, seen = cv2.VideoCapture(str(p)), 0, None, []
    while (r := c.read())[0]:
        small = cv2.resize(r[1], (160, 160), interpolation=cv2.INTER_AREA).astype(int)
        if last is not None and np.abs(small - last).mean() > 0.2:
            seen.append(n)
        last, n = small, n + 1
    missing = [k for k in CUTS if k not in seen]
    print(p.name, n, "frames; planned cuts without a picture change:", missing)
    x = sound(p)
    for at in (3, 18.2):
        a = x[int(at * rate) : int((at + 1.2) * rate)]
        b = source[int((at - 0.05) * rate) : int((at + 1.25) * rate)]
        lag = signal.correlate(b, a, "valid", method="fft").argmax() / rate - 0.05
        print(f"  sound offset at {at} s: {lag * 1000:.2f} ms")
        bad += [lag] if abs(lag) > 0.005 else []
    bad += [n] if n != 591 else []
print("GREEN" if not bad else f"RED {bad}")
raise SystemExit(bool(bad))
