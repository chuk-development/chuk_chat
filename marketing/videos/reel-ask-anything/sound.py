"""Eight bars of the Mist mix, sample exact, and the sounds of the app in use.

    python3 sound.py     -> _scratch/ask/work/sound.wav
"""

import subprocess as sp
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
end = (last - first) / rate
x *= np.interp(t, [0, 0.006, end - 0.08, end], [0, 1, 1, 0])[:, None]
rng = np.random.default_rng(5)


def add(frame, y, peak, pan=0.0):
    i = round(frame / 30 * rate)
    y = y[: n - i] * peak / np.max(np.abs(y))
    x[i : i + len(y)] += y[:, None] * np.sqrt([1 - pan, 1 + pan])


def hiss(ms, lo, hi, decay):
    k = np.arange(round(ms / 1000 * rate)) / rate
    sos = signal.butter(2, [lo, hi], fs=rate, btype="band", output="sos")
    return signal.sosfilt(sos, rng.normal(size=len(k))) * np.exp(-k * decay) * np.minimum(1, k * 5000)


def body(ms, hz, decay):
    k = np.arange(round(ms / 1000 * rate)) / rate
    return np.sin(2 * np.pi * hz * k) * np.exp(-k * decay) * np.minimum(1, k * 3000)


def key(frame, level=1.0):
    add(frame, hiss(20, 1800, 7500, 330), 0.12 * level, rng.uniform(-0.3, 0.3))
    add(frame, body(34, rng.uniform(180, 230), 130), 0.08 * level)


# The hook is typed almost alone, so its keys carry it. One key per letter.
for i, frame in enumerate(np.linspace(14, 34.2, 22)):
    key(frame + rng.uniform(-0.25, 0.25), 1.5 if i == 21 else rng.uniform(0.75, 1.15))
# Later the music leads: one key for two letters.
for a, b, letters in ((129, 141, 23), (157, 174, 28), (189, 201, 21), (369, 388, 27)):
    for frame in np.linspace(a, b, letters // 2):
        key(frame, rng.uniform(0.6, 0.9))
# In the gap the sentence turns into ciphertext: a run of ticks, rising.
for i, frame in enumerate(np.linspace(76, 82.4, 16)):
    add(frame, hiss(14, 2200 + 260 * i, 9000, 420), 0.05 + 0.009 * i, rng.uniform(-0.5, 0.5))
# Send, on the card.
add(416, hiss(10, 2000, 9000, 700), 0.3, 0.2)
add(416, body(28, 240, 160), 0.16, 0.2)
add(420, hiss(8, 2600, 10000, 800), 0.2, 0.2)

print(f"peak {np.max(np.abs(x)):.3f}")
x = np.clip(x, -0.985, 0.985)
out = repo / "_scratch/ask/work/sound.wav"
sp.run(
    f"ffmpeg -v error -y -f f32le -ar {rate} -ac 2 -i - -c:a pcm_s24le {out}".split(),
    input=x.astype("<f4").tobytes(),
    check=True,
)
