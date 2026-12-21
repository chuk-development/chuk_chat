"""Supply the quiet first 1.48 seconds with the selector's own clicks and sweep."""

from pathlib import Path
import subprocess as sp
import numpy as np

base = Path(__file__).resolve().parent
rate = 44100
rng = np.random.default_rng(108)
t = np.arange(round(1.48 * rate)) / rate
mix = np.zeros((len(t), 2))


def tap(at, gain, hz, pan):
    x = np.maximum(t - at, 0)
    wave = (
        np.sin(2 * np.pi * hz * x) + 0.43 * np.sin(2 * np.pi * hz * 2.7 * x)
    ) * np.exp(-173 * x)
    wave += rng.normal(0, 0.35, len(t)) * np.exp(-280 * x) * (x > 0)
    mix[:] += gain * wave[:, None] * np.sqrt([1 - pan, 1 + pan])


tap(0.145, 0.21, 860, -0.33)
tap(0.185, 0.085, 1080, -0.28)
for i in range(5):
    tap(0.895 + 0.072 * i, 0.038, 922 + 31 * i, 0.05 * i)
for at, duration, gain in [(0.21, 0.32, 0.11), (1.17, 0.31, 0.16)]:
    s = np.clip((t - at) / duration, 0, 1)
    air = np.convolve(rng.normal(size=len(t)), np.hanning(55) / 46, "same")
    mix += gain * (air * np.sin(s * np.pi) ** 2)[:, None] * np.column_stack([1 - s, s])
mix += (
    0.09
    * (np.sin(2 * np.pi * (79 * t - 11 * t * t)) * np.sin(np.pi * t / 1.48) ** 3)[
        :, None
    ]
)
sp.run(
    [
        "ffmpeg",
        "-v",
        "error",
        "-y",
        "-i",
        str(base / "../../../_scratch/reel/clean.m4a"),
        "-f",
        "f32le",
        "-ar",
        str(rate),
        "-ac",
        "2",
        "-i",
        "-",
        "-filter_complex",
        "[0:a][1:a]amix=inputs=2:duration=first:normalize=0,apad=whole_len=1779611",
        "-t",
        "40.354",
        "-c:a",
        "aac",
        "-b:a",
        "256k",
        str(base / "mix.m4a"),
    ],
    input=mix.astype("<f4").tobytes(),
    check=True,
)
