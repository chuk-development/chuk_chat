"""Measure the beat grid of the local "Mist" recording. Writes beats.json.

Tempo: lag of the highest bar-to-bar correlation above 2 kHz.
Phase: median offset of sharp attacks that sit near bar lines.
"""

import json
import subprocess as sp
from pathlib import Path

import numpy as np
from scipy import signal

repo = Path(__file__).resolve().parents[3]
rate = 44100
x = np.frombuffer(
    sp.check_output(
        ["ffmpeg", "-v", "error", "-i", str(repo / "_scratch/reel/reference.mp4")]
        + f"-map 0:a:0 -ac 1 -ar {rate} -f f32le -".split()
    ),
    "<f4",
).astype(float)


def band(lo, hi):
    f = [lo, hi] if hi else lo
    kind = "band" if hi else "high"
    return signal.sosfiltfilt(
        signal.butter(3, f, fs=rate, btype=kind, output="sos"), x
    )


high, bass = band(2000, None), band(35, 130)


def lag(at, bars, span=2.0, slack=0.06):
    n, i = int(span * rate), int(at * rate)
    j = i + int((bars * 32 / 13 - slack) * rate)
    a, b = high[i : i + n], high[j : j + n + int(2 * slack * rate)]
    c = signal.correlate(b, a, "valid", method="fft")
    e = np.r_[0, np.cumsum(b**2)]
    c /= np.sqrt((e[n:] - e[:-n]) * np.sum(a**2))
    return (j - i + c.argmax()) / rate / bars


bar = float(np.median([lag(t, 8) for t in np.arange(7, 17, 1.0)]))
step = bar / 16
hop = rate / 1000
env = np.abs(high[: int(len(high) // 44.1 * 44.1)])
env = np.array([env[int(k * hop) : int((k + 1) * hop)].max() for k in range(int(len(env) / hop) - 1)])
rise = env.copy()
rise[13:] -= np.array([env[k - 13 : k - 1].mean() for k in range(13, len(env))])
peaks, _ = signal.find_peaks(rise, height=0.25 * rise.max(), distance=60)
times = peaks / 1000
rough = 9.0
near = [(t - rough + bar / 2) % bar - bar / 2 for t in times if t > 9]
phase = rough + float(np.median([r for r in near if abs(r) < 0.03])) - bar
low = np.abs(signal.hilbert(bass))


def boom(t):
    i = int(t * rate)
    return float(low[i : i + int(0.09 * rate)].max() / low.max())


attacks = []
for t in times:
    k = (t - phase) / step
    if k < -0.5:
        continue
    attacks.append(
        {
            "t": round(float(t), 3),
            "bar": int(round(k) // 16),
            "step16": int(round(k) % 16),
            "off_grid_ms": round((k - round(k)) * step * 1000, 1),
            "attack": round(float(rise[int(round(t * 1000))] / rise.max()), 2),
            "bass": round(boom(t), 2),
        }
    )
off = np.array([abs(a["off_grid_ms"]) for a in attacks])
out = {
    "source": "_scratch/reel/reference.mp4",
    "bpm": round(240 / bar, 3),
    "quarter_s": round(bar / 4, 5),
    "sixteenth_s": round(step, 5),
    "bar_0_s": round(phase, 3),
    "bars_s": [round(phase + b * bar, 3) for b in range(-2, 14)],
    "on_grid_within_20ms": round(float(np.mean(off < 20)), 2),
    "final_hit_s": round(phase + 13 * bar, 3),
    "attacks": attacks,
}
(Path(__file__).parent / "beats.json").write_text(json.dumps(out, indent=1))
print({k: v for k, v in out.items() if k != "attacks"})
for b in range(0, 14):
    print(b, " ".join(f"{a['step16']}@{a['t']}({a['attack']}/{a['bass']})" for a in attacks if a["bar"] == b))
