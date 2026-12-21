"""Mix the 120 BPM instrumental, physical transients and no-music alternate."""

from pathlib import Path
import sys
import numpy as np
from scipy import signal
import soundfile as sf

root = Path(sys.argv[1])
rate = 48000
seed = np.random.default_rng(42)
bed, sr = sf.read(root / "score.wav")
assert sr == rate and bed.shape == (rate * 20, 2)
fx = np.zeros_like(bed)


def cue(at, mono, peak, pan=0):
    first = round(at * rate)
    wave = mono[: len(fx) - first].copy()
    wave *= 10 ** (peak / 20) / max(abs(wave))
    wave[-250:] *= np.linspace(1, 0, 250)
    fx[first : first + len(wave)] += wave[:, None] * np.sqrt([1 - pan, 1 + pan])


def recording(asset, at, duration, peak, offset=0, speed=1, pan=0):
    src, hz = sf.read(root / f"{asset}.wav", always_2d=True)
    s = src[round(offset * hz) : round((offset + duration * speed) * hz)].mean(1)
    cue(at, signal.resample(s, round(len(s) * rate / hz / speed)), peak, pan)


def brush(at, duration, peak, freq, pan=0):
    t = np.arange(round(duration * rate)) / rate
    grain = signal.sosfilt(
        signal.butter(2, [freq, freq * 3], btype="bandpass", fs=rate, output="sos"),
        seed.normal(size=len(t)),
    )
    env = np.sin(np.pi * t / duration) ** 1.2 * (
        0.68 + 0.21 * np.sin(72 * t) + 0.1 * np.cos(123 * t)
    )
    cue(at, grain * env, peak, pan)


def hit(at, peak):
    t = np.arange(round(0.34 * rate)) / rate
    cue(
        at,
        np.sin(2 * np.pi * (62 * t + 4.4 * (1 - np.exp(-36 * t)))) * np.exp(-17 * t),
        peak,
    )
    brush(at, 0.048, peak - 2, 900)


hit(0, -14)
brush(0.47, 0.26, -13, 1550, -0.22)
# Paper feed and the motor winding down into a full beat of silence.
recording(1433, 1.48, 0.93, -12, speed=0.85)
recording(1133, 1.99, 0.32, -15, speed=1.19, pan=0.25)
hit(2.5, -10)
brush(2.57, 0.225, -14, 1270)
for i in range(4):
    recording(
        1133, 4 + i * 0.25, 0.10, -16 - i, offset=0.025, speed=1.3, pan=(-1) ** i * 0.26
    )
for i in range(3):
    recording(
        1391,
        5 + i * 0.5,
        0.42,
        -14,
        offset=0.83 + i * 1.27,
        speed=1.12,
        pan=(i - 1) * 0.19,
    )
brush(6.48, 0.32, -13, 1900)
brush(7.74, 0.64, -15, 137, -0.28)
brush(8.13, 1.89, -21, 244, 0.23)
for i in range(3):
    recording(1133, 10 + i * 0.5, 0.34, -12, speed=0.84 + i * 0.18, pan=0.21 * (i - 1))
brush(11.1, 0.31, -12, 1720)
brush(11.67, 0.67, -17, 295)
recording(1433, 13.48, 0.63, -17, speed=0.69)
for i in range(3):
    brush(15.5 + i * 0.1, 0.24, -15, 690 + i * 437, pan=0.18 * (i - 1))
hit(18, -16)
for name, a in [("score-mix", 0.72 * bed + fx), ("effects", fx)]:
    # Gentle ceiling to leave headroom for AAC.
    sf.write(root / (name + ".wav"), 0.88 * np.tanh(a / 0.88), rate, subtype="PCM_24")
