"""Eight bars of the Mist mix, sample exact, and six small sounds.

    python3 sound.py wide|tall     -> _scratch/time/work/<fmt>.wav
"""
import subprocess as sp
import sys
from pathlib import Path

import numpy as np
from scipy import signal

repo = Path(__file__).resolve().parents[3]
rate, first, last = 44100, 179816, 1048247  # 4.077462 s .. 23.769769 s
raw = sp.check_output(
    ["ffmpeg", "-v", "error", "-i", str(repo / "marketing/videos/reel-mist/mix.m4a")]
    + f"-ac 2 -ar {rate} -f f32le -".split()
)
x = np.frombuffer(raw, "<f4").reshape(-1, 2)[first:last].astype(float)
n = round(591 / 30 * rate)
x = np.pad(x, ((0, n - len(x)), (0, 0)))
t = np.arange(n) / rate
f = lambda frame: frame / 30

# After the app is gone the room opens: quieter, and without the low bed.
thin = signal.sosfilt(signal.butter(2, 170, fs=rate, btype="high", output="sos"), x, axis=0) * 0.5
w = np.interp(t, [f(453), f(453) + 0.03, f(517) - 0.012, f(517) - 0.002], [0, 1, 1, 0])[:, None]
x = x * (1 - w) + thin * w
x *= np.interp(t, [0, 0.006], [0, 1])[:, None]
end = (last - first) / rate
x *= np.interp(t, [end - 0.08, end], [1, 0])[:, None]
rng = np.random.default_rng(5)


def add(at, y, peak, pan=0.0):
    i = round(at * rate)
    y = y[: n - i] * peak / np.max(np.abs(y))
    x[i : i + len(y)] += y[:, None] * np.sqrt([1 - pan, 1 + pan])


def hiss(ms, lo, hi, decay):
    k = np.arange(round(ms / 1000 * rate)) / rate
    sos = signal.butter(2, [lo, hi], fs=rate, btype="band", output="sos")
    return signal.sosfilt(sos, rng.normal(size=len(k))) * np.exp(-k * decay) * np.minimum(1, k * 5000)


def body(ms, hz, decay):
    k = np.arange(round(ms / 1000 * rate)) / rate
    return np.sin(2 * np.pi * hz * k) * np.exp(-k * decay) * np.minimum(1, k * 3000)


# Keys: one per word and one inside it, not one per letter.
for frame in (222, 226, 231, 236, 240, 245, 249, 254, 259, 263, 268):
    add(f(frame), hiss(20, 1800, 7500, 330), 0.13, rng.uniform(-0.3, 0.3))
    add(f(frame), body(34, rng.uniform(180, 230), 130), 0.09)
# Send.
add(f(295), hiss(16, 1500, 6000, 420), 0.2, 0.15)
add(f(295), body(50, 330, 90), 0.12, 0.15)
# The close button: down on 451, up on 453, and the app is gone.
add(f(451), hiss(9, 2000, 9000, 700), 0.34)
add(f(451), body(26, 240, 170), 0.16)
add(f(453), hiss(8, 2600, 10000, 800), 0.26)

print(f"peak {np.max(np.abs(x)):.3f}")
x = np.clip(x, -0.985, 0.985)
sp.run(
    f"ffmpeg -v error -y -f f32le -ar {rate} -ac 2 -i - -c:a pcm_s24le {repo}/_scratch/time/work/{sys.argv[1]}.wav".split(),
    input=x.astype("<f4").tobytes(),
    check=True,
)
