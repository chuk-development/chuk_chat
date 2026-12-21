"""Conform the local Mist recording. Preserve pitch, tempo, effects and stereo."""

from pathlib import Path
import subprocess as sp
import numpy as np
from scipy import signal

base = Path(__file__).resolve().parent
src = base.parents[2] / "_scratch/reel"
rate = 44100


def read(audio):
    data = sp.check_output(
        [
            "ffmpeg",
            "-loglevel",
            "error",
            "-i",
            str(audio),
            "-map",
            "0:a:0",
            "-ac",
            "2",
            "-ar",
            str(rate),
            "-f",
            "f32le",
            "-",
        ]
    )
    return np.frombuffer(data, "<f4").reshape(-1, 2).copy()


def splice(a, b, cut, length):
    w = round(length * rate)
    i = round(cut * rate)
    f = np.sin(np.linspace(0, np.pi / 2, w))[:, None] ** 2
    b[i - w : i] = a[i - w : i] * (1 - f) + b[i - w : i] * f
    b[: i - w] = a[: i - w]
    return b


# A half-time quarter is 8/13 s. Measured onset phase is 6.539 s.
# Close the intro before the first full drum hit, then skip five complete
# 4/4 bars. Crossfade ahead of the common attack to keep its edge intact.
song = splice(read(src / "clean.m4a"), read(src / "reference.mp4"), 6.805, 0.145)
jump = round(5 * 32 / 13 * rate)
mix = splice(song, song[jump:].copy(), 18.842, 0.046)
mix = np.pad(mix, ((0, max(0, round(842 * rate / 30) - len(mix))), (0, 0)))
rng = np.random.default_rng(411)


def cue(at, x, peak, pan=0):
    i = round(at * rate)
    mix[i : i + len(x)] += (
        peak * x[:, None] / np.max(abs(x)) * np.sqrt([1 - pan, 1 + pan])
    )


def air(at, length, lo, hi, peak, pan):
    t = np.arange(round(length * rate)) / rate
    x = signal.sosfilt(
        signal.butter(2, [lo, hi], fs=rate, btype="bandpass", output="sos"),
        rng.normal(size=len(t)),
    )
    cue(at, x * np.sin(t * np.pi / length) ** 2, peak, pan)


def tap(at, hz, peak, pan=0):
    t = np.arange(round(0.16 * rate)) / rate
    x = np.sin(2 * np.pi * hz * (t + 0.009 * (1 - np.exp(-154 * t)))) * np.exp(-59 * t)
    cue(at, x, peak, pan)


# The narrator had covered the cold open. Replace it with mechanical type,
# a reversed paper drag, and one steel click at the locked pose.
for i, at in enumerate([0, 0.187, 0.404, 0.636, 0.762, 0.918, 1.076, 1.226]):
    tap(
        at,
        182 if i == 0 else 710 + 90 * (i % 3),
        0.42 if not i else 0.14,
        i * 0.09 - 0.32,
    )
    air(at, 0.038, 900, 5200, 0.24, -0.22 + 0.055 * i)
air(1.13, 0.436, 140, 2700, 0.19, 0.15)
tap(1.507, 78, 0.28)
air(3.017, 0.44, 500, 3950, 0.09, 0.38)
for t in [4.807, 4.851]:
    air(t, 0.044, 1150, 8040, 0.23, 0.22)
    tap(t + 0.003, 1220, 0.18, 0.28)
tap(4.819, 133, 0.25)
# Linear gain keeps the full-level drop undistorted.
mix *= 0.94
np.clip(mix, -0.97, 0.97, out=mix)
sp.run(
    [
        "ffmpeg",
        "-loglevel",
        "error",
        "-y",
        "-f",
        "f32le",
        "-ar",
        str(rate),
        "-ac",
        "2",
        "-i",
        "-",
        "-c:a",
        "aac",
        "-b:a",
        "256k",
        str(base / "mix.m4a"),
    ],
    input=mix.astype("<f4").tobytes(),
    check=True,
)
