"""Frame-cued product sounds and two alternate mixes. No speech or samples."""

from pathlib import Path
import subprocess as sp
import sys
import numpy as np
from scipy import signal
from scipy.io import wavfile

base = Path(__file__).resolve().parent
work = base.parents[2] / "_scratch/features"
rate, source = wavfile.read(work / "music.wav")
assert rate == 48000 and len(source) == 1936800
music = source.astype(float) / 32768
fx = np.zeros_like(music)
rng = np.random.default_rng(451)


def clock(seconds):
    return np.arange(round(seconds * rate)) / rate


def place(at, x, db, pan=0):
    a = round(rate * at)
    x = x / np.max(np.abs(x)) * 10 ** (db / 20)
    fx[a : a + len(x)] += x[:, None] * np.sqrt([1 - pan, 1 + pan])


def air(at, length, lo, hi, db, pan=0):
    t = clock(length)
    noise = signal.sosfilt(
        signal.butter(2, [lo, hi], fs=rate, btype="bandpass", output="sos"),
        rng.normal(size=len(t)),
    )
    place(at, noise * np.sin(np.pi * t / length) ** 2.1, db, pan)


def drop(at, hz, db, pan=0):
    t = clock(0.27)
    x = np.sin(2 * np.pi * hz * (t + 0.016 * (1 - np.exp(-87 * t))))
    place(at, x * np.exp(-30 * t) * np.minimum(1, t / 0.0015), db, pan)


# Same two pitched notes and envelope as the call worker's connect cue.
def bell(at, hz, length, db, pan=0):
    t = clock(length)
    x = np.sin(np.pi * 2 * hz * t) + 0.18 * np.sin(np.pi * 4 * hz * t)
    place(
        at,
        x
        * np.exp(-6 * t)
        * np.clip(t / 0.008, 0, 1)
        * np.clip((length - t) / 0.02, 0, 1),
        db,
        pan,
    )


drop(0.04, 172, -14)
air(0.33, 0.31, 1200, 4200, -22, 0.2)
air(1.23, 0.43, 250, 4600, -18)
drop(1.49, 380, -18)
air(2.59, 0.66, 110, 3700, -17, -0.1)
drop(2.92, 528, -16)
air(3.28, 0.68, 610, 6450, -20, 0.4)
# Shackle hits at frame 142. A dry catch and brief steel resonances follow.
snap = 142 / 30
for d, hz, db in [(0, 113, -10), (0.042, 278, -17), (0.069, 814, -22)]:
    drop(snap + d, hz, db, 0.31)
for d, hz in [(0, 1700), (0.039, 760), (0.075, 1430)]:
    air(snap + d - 0.011, 0.023, hz, hz * 4, -12, 0.34)
for hz in (1427, 3155, 3821):
    t = clock(0.32)
    place(snap, np.sin(2 * np.pi * hz * t) * np.exp(-26 * t), -26, 0.31)
air(6.11, 0.48, 145, 3200, -16)
for j in range(9):
    drop(6.57 + 0.047 * j, 350 + 90 * j, -28, 0.15 * (j - 4))
air(8.43, 0.57, 290, 2200, -17)
for at in [9.18, 9.58, 9.81, 10.06, 10.34]:
    drop(at, 685, -25)
bell(11.31, 659.25, 0.35, -17)
bell(11.42, 987.77, 0.45, -18)
air(15.49, 0.62, 120, 2400, -20)
air(16.34, 0.9, 280, 2750, -19, -0.4)
for i in range(2):
    drop(17.7 + 0.51 * i, 531 + i * 155, -19, 0.3)
for i in range(3):
    drop(21.34 + i * 0.14, 353 + i * 98, -17, 0.45 * (i - 1))
for sec in [25.07, 27.17, 29.27]:
    air(sec - 0.2, 0.41, 280, 3240, -20, -0.26)
    drop(sec + 0.09, 186, -17)
for i in range(3):
    drop(27.39 + 0.23 * i, 735 + 79 * i, -23, 0.4)
air(29.48, 0.36, 810, 6200, -23, 0.37)
bell(32.03, 880, 0.4, -19)
bell(32.14, 1320, 0.53, -24)
air(35.78, 0.94, 345, 3200, -19)


def save(path, data):
    pipe = [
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
        str(path),
    ]
    sp.run(
        pipe, input=(0.92 * np.tanh(data / 0.92)).astype("<f4").tobytes(), check=True
    )


save(base / "mix.m4a", music + fx)
save(work / "effects.m4a", fx)
if "--reference" in sys.argv:
    data = sp.check_output(
        [
            "ffmpeg",
            "-v",
            "error",
            "-i",
            str(work.parent / "reel/clean.m4a"),
            "-ar",
            "48000",
            "-ac",
            "2",
            "-f",
            "f32le",
            "-",
        ]
    )
    clip = np.frombuffer(data, "<f4").reshape(-1, 2)[: len(fx)]
    save(work / "alternate.m4a", 0.55 * clip + fx[: len(clip)])
