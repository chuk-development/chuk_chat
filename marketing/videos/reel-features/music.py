"""After Hours. Original stereo instrumental, keyed to the feature film's cuts."""

from pathlib import Path
import numpy as np
from scipy import signal
from scipy.io import wavfile

SR = 48000
duration = 40.35
rng = np.random.default_rng(1284)
sin, exp, tau = np.sin, np.exp, 2 * np.pi


def t(s):
    return np.arange(round(s * SR)) / SR


time = t(duration)
kit, sub, instrument, send = np.zeros((4, len(time), 2))
pump = np.ones_like(time)


def place(bus, at, x, pan=0):
    i = round(SR * at)
    stop = min(len(x), len(time) - i)
    if stop > 0:
        bus[i : i + stop] += x[:stop, None] * np.sqrt([1 - pan, 1 + pan])


def texture(u, lo, h):
    filt = signal.butter(2, [lo, h], fs=SR, btype="bandpass", output="sos")
    x = signal.sosfilt(filt, rng.standard_normal(len(u)))
    return x / np.std(x)


def env(u, a=0.002, r=0.04):
    return np.minimum(u / a, 1) * np.clip((u[-1] - u) / r, 0, 1)


def pitch(note):
    return 440 * 2 ** ((note - 69) / 12)


def kick(at, v=1, deep=False):
    u = t(0.59 if deep else 0.36)
    phase = tau * (
        u * (44 if deep else 51)
        + 2.12 * (1 - exp(-49 * u))
        + 0.18 * (1 - exp(-340 * u))
    )
    body = sin(phase) * exp(-(7.4 if deep else 12) * u)
    top = 0.21 * texture(u, 800, 7240) * exp(-300 * u)
    place(kit, at, 0.82 * v * np.tanh(2.1 * body + top) * env(u, 0.00035, 0.053))
    i = round(at * SR)
    pump[i : i + len(u)] *= 1 - np.minimum(0.93, 0.84 * v) * exp(-11 * u)


def snare(at, v=1):
    u = t(0.34)
    x = sin(tau * (u * 201 + 0.32 * (1 - exp(-112 * u)))) * exp(
        -35 * u
    ) + 0.56 * texture(u, 1050, 12200) * exp(-24 * u)
    place(kit, at, 0.52 * v * np.tanh(1.47 * x) * env(u, 0.0005))
    for j in range(3):
        clap = texture(u, 812, 3200) * exp(-[48, 55, 17][j] * u) * env(u, 0.00035)
        place(kit, at + 0.009 * j, 0.122 * v * clap, [-0.42, 0.51, -0.1][j])
    place(send, at, 0.24 * v * x)


def hat(at, v=1, open_hat=False):
    u = t(0.225 if open_hat else 0.096)
    x = texture(u, 6710, 15890) + 0.26 * sum(
        sin(tau * u * f) for f in [3870, 5992, 8031, 10043]
    )
    place(
        kit,
        at,
        0.098 * v * x * exp(-(18 if open_hat else 60) * u) * env(u, 0.00035, 0.02),
        rng.uniform(-0.62, 0.62),
    )


def sweep(at, length, v=0.07):
    u = t(length)
    for pan in [-0.7, 0.7]:
        x = texture(u, 460, 7600) * exp(5 * (u / length - 1)) * env(u, 0.01, 0.005)
        place(kit, at - length, v * x, pan)


def bass(at, n, length, v=1, slide=0):
    u = t(length)
    p = (
        tau
        * pitch(n)
        * (
            u
            + 0.00055 * sin(22 * u)
            + (2 ** (slide / 12) - 1) * 0.028 * (1 - exp(-u / 0.028))
        )
    )
    body = (
        sin(p)
        + 0.31 * sin(2 * p + 0.15)
        + 0.15 * sin(3 * p + 0.28)
        + 0.11 * sin(p * 4.04)
    )
    x = np.tanh(1.6 * body) * env(u, 0.008, 0.075) * (0.65 + 0.35 * exp(-6 * u))
    place(sub, at, 0.57 * v * x)


def pad(at, notes, length, v=1):
    u = t(length)
    for j, n in enumerate(notes):
        pan = (-1) ** j * 0.59
        f = tau * pitch(n)
        p = f * u + 0.013 * sin(23 * u) + 0.07 * sin(8 * u)
        for side in (-1, 1):
            a = p * (1 + 0.003 * side)
            tone = sin(a) + 0.21 * sin(2.005 * a) + 0.17 * sin(3 * a) * exp(-2 * u)
            x = 0.06 * v * env(u, 0.104, 0.42) * tone * (0.8 + 0.2 * sin(3.1 * u + j))
            place(instrument, at, x, pan + side * 0.27)
            place(send, at, x * 0.41, pan)


def tine(at, n, length, v=0.26, pan=0, echo=False, soft=False):
    u = t(length)
    p = tau * pitch(n) * u + 0.028 * sin(29 * u)
    a = (0.52 if soft else 1.71) * sin(p * 2.008) * exp(-16 * u)
    tone = 0.52 * (sin(0.9985 * p + a) + sin(1.0015 * p + a)) + 0.28 * sin(2.004 * p)
    tone += 0.15 * sin(3.014 * p) * exp(-6 * u) + 0.1 * sin(6.011 * p) * exp(-15 * u)
    x = (
        (np.tanh(1.15 * tone) + 0.063 * texture(u, 680, 3520) * exp(-104 * u))
        * env(u, 0.003, min(length * 0.27, 0.26))
        * v
        * exp(-(1.64 if soft else 3.38) * u)
    )
    place(instrument, at, x, pan)
    place(send, at, x * 0.72, pan)
    if echo:
        for i in range(3):
            place(
                instrument,
                at + 0.321 * (i + 1),
                x * [0.245, 0.124, 0.062][i],
                (-1) ** i * 0.58,
            )


def stab(at, chord, v, length=0.48):
    for j, n in enumerate(chord):
        tine(at + j * 0.004, n, length, v * 0.136, (-1) ** j * 0.45, soft=True)


def motif(at, notes, beat, v=1, steps=(0, 3, 6, 9, 10, 14)):
    for i, (n, step) in enumerate(zip(notes, steps)):
        tine(
            at + beat * (step * 0.25 + 0.032 * (step % 2)),
            n,
            0.76,
            0.26 * v * (0.75 if i == 3 else 1),
            0.18 * sin(i),
            i in (2, 5),
        )


# Dark B minor to luminous D major. The four-note cell comes back in three registers.
bm = [50, 57, 59, 62, 66]
g = [50, 55, 59, 62, 69]
d = [50, 54, 57, 61, 64]
a = [49, 52, 57, 59, 64]
em = [52, 55, 59, 62, 66]
fs = [49, 54, 58, 61, 64]

# Privacy challenge and cut to a metal latch.
for at, n, voicing, length in [
    (0, 35, bm, 1.5),
    (1.5, 31, g, 1.63),
    (3.13, 28, em, 1.6),
    (4.73, 30, fs, 1.77),
]:
    kick(at, 0.96, True)
    bass(at, n, length * 0.92, 0.93, -3)
    stab(at, voicing, 1.11, 0.76)
    pad(at, voicing, length + 0.24, 0.86)
motif(0.14, [78, 74, 73, 71], 0.394, 0.86, (0, 3, 6, 10))
motif(1.7, [71, 74, 81], 0.43, 0.88, (0, 3, 7))
for i in range(8):
    tine(
        3.13 + i * 0.2,
        [64, 66, 67, 71, 74, 76, 78, 83][i],
        0.59,
        0.195,
        (-1) ** i * 0.33,
    )
for i in range(7):
    hat(4.73 + i * 0.2, 0.36 + i * 0.1)
    if i >= 3:
        snare(4.73 + i * 0.2, 0.06 + (i - 3) * 0.10)
sweep(3.13, 0.53)
sweep(4.73, 0.46)
sweep(6.41, 1.52, 0.109)


def bar(start, stop, root, notes, lead, variant, level=1):
    """Four beats; each section modulates its pulse to the shot length."""
    beat = (stop - start) / 4

    def grid(i):
        return start + beat * (i * 0.25 + 0.035 * (i % 2))

    choices = [(0, 6, 9, 14), (0, 3, 7, 10), (0, 4, 8, 12), (0, 6, 10, 13)]
    for i in choices[variant]:
        kick(grid(i), level * (1 if i == 0 else 0.83))
    for i in [4, 12]:
        snare(grid(i) + 0.004, 0.91 * level)
    for i in [3, 11, 15]:
        snare(grid(i), rng.uniform(0.09, 0.24) * level)
    for i in range(16):
        if i % 2 == 0 or rng.random() > 0.5:
            hat(
                grid(i) + rng.uniform(0, 0.003),
                [0.47, 0.24, 0.89, 0.34][i % 4] * level,
                i in (6, 14),
            )
    for i, n, steps in [
        (0, root, 4.2),
        (5, root + 12, 1.9),
        (8, root, 2.65),
        (11, root + 7, 2.3),
        (14, root, 1.9),
    ]:
        bass(
            grid(i),
            n,
            steps * beat / 4,
            level * (0.96 if n == root else 0.64),
            -5 if i == 8 else 0,
        )
    pad(start, notes, stop - start + 0.18, 0.58)
    for i, v in [(0, 1), (3, 0.78), (7, 0.68), (10, 1.1), (14, 0.59)]:
        stab(grid(i), notes, v * level, beat * 0.68)
    motif(start, lead, beat, level)
    sweep(stop, 0.31, 0.046 * level)


# Models carousel, quick two-step under the spin.
bar(6.5, 8.1, 35, bm, [78, 74, 73, 74, 71, 66], 0)
bar(8.1, 9.7, 31, g, [71, 74, 81, 78, 76, 74], 1)
bar(9.7, 11.3, 33, a, [73, 76, 81, 83, 81, 76], 3)
# Space for the voice-mode artwork. Distant ticks and breathing pads.
for at, n, notes in [(11.3, 35, bm), (13.565, 31, g)]:
    kick(at, 0.76, True)
    bass(at, n, 2.07, 0.77)
    pad(at, notes, 2.49, 0.97)
    stab(at, notes, 1.21, 0.98)
    for i, nn in enumerate(notes[::-1]):
        tine(at + 0.28 + 0.28 * i, nn + 12, 1.24, 0.177, 0.4 * sin(i * 1.3), True, True)
    for step in (2, 5, 6, 7):
        hat(at + step * 0.283, 0.46)
snare(14.7, 0.46)
sweep(15.83, 1.02)
# Device handoff, wide melodic answer.
bar(15.83, 17.66, 26, d, [78, 81, 85, 81, 78, 76], 2, 0.91)
bar(17.66, 19.5, 33, a, [76, 73, 71, 73, 76, 81], 0, 0.95)
bar(19.5, 21.33, 35, bm, [78, 74, 73, 71, 74, 78], 1)
# Playful, plucked Sidekick entrance.
bar(21.33, 23.2, 31, g, [83, 78, 79, 78, 74, 71], 3)
bar(23.2, 25.07, 33, a, [81, 76, 73, 71, 73, 76], 0)
for start, root, notes, lead, variant in [
    (25.07, 35, bm, [78, 74, 73, 71, 74, 78], 0),
    (27.17, 31, g, [83, 79, 78, 74, 71, 74], 1),
    (29.27, 33, a, [81, 76, 73, 71, 73, 76], 3),
]:
    sweep(start, 0.49, 0.075)
    bar(start, start + 2.10, root, notes, lead, variant)
    snare(start, 0.68)
    stab(start, [n + 12 for n in notes], 0.84, 0.48)
# Cheer resolves up an octave, strip back to the closing motif.
sweep(31.37, 0.68)
kick(31.37, 1.08, True)
snare(31.37, 0.88)
pad(31.37, d, 2.9, 1.11)
bass(31.37, 26, 2.31)
stab(31.37, d, 1.47, 0.88)
for i, n in enumerate([66, 69, 74, 78, 81, 85, 86]):
    tine(31.37 + 0.117 * i, n, 1.24, 0.244, 0.33 * sin(i), i == 6)
for i in range(11):
    hat(31.37 + 0.233 * i, 0.77 - 0.048 * i, i % 2 == 1)
for at in [32.305, 33.24]:
    snare(at, 0.66)
kick(32.77, 0.77)
kick(34.17, 0.77, True)
bass(34.17, 33, 1.92, 0.76)
pad(34.17, a, 2.53, 0.81)
motif(34.17, [76, 73, 69, 71], 0.58, 0.85, (0, 3, 6, 10))
sweep(36.50, 0.81, 0.068)
kick(36.50, 0.91, True)
bass(36.50, 26, 2.71, 0.86)
pad(36.50, d, 3.54, 0.9)
stab(36.50, d, 1.13, 2.5)
for at, n in [(36.5, 78), (36.785, 74), (37.061, 81)]:
    tine(at, n, 2.81, 0.202, 0.04, True, True)

# Diffuse stereo reflections. The sub is centred and ducks under the transients.
u = t(2.29)
for ch in range(2):
    ir = texture(u, 288, 5450) * env(u, 0.066, 0.24) * exp(-3.5 * u)
    ir /= np.linalg.norm(ir)
    wet = signal.fftconvolve(send[:, ch], ir)[: len(time)]
    instrument[:, ch] += 0.38 * wet
mix = (
    np.tanh(1.09 * kit)
    + instrument * (0.35 + 0.65 * pump[:, None])
    + sub * pump[:, None]
)
mix = signal.sosfilt(
    signal.butter(2, 27, btype="highpass", fs=SR, output="sos"), mix, axis=0
)
mix = np.tanh(mix * 1.04) * 0.621
mix *= np.clip((duration - time[:, None]) / 1.65, 0, 1) ** 1.68
mix *= np.maximum(
    np.clip((6.41 - time) / 0.056, 0, 1), np.clip((time - 6.4995) / 0.0005, 0, 1)
)[:, None]
path = Path(__file__).resolve().parents[3] / "_scratch/features"
path.mkdir(parents=True, exist_ok=True)
wavfile.write(path / "music.wav", SR, (mix * 32767).astype("<i2"))
