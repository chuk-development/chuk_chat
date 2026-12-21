"""Original 120 BPM instrumental. Run score.py OUTPUT_DIR to print the 20 s master."""

import sys
from pathlib import Path

import numpy as np
from scipy import signal
from scipy.io import wavfile

SR = 48000
rng = np.random.default_rng(4331)
tau = 2 * np.pi


def time(seconds):
    return np.arange(round(seconds * SR)) / SR


clock = time(20)
drums, music, space = np.zeros((3, len(clock), 2))
duck = np.ones_like(clock)


def add(bus, start, x, pan=0):
    i = round(start * SR)
    n = min(len(x), len(bus) - i)
    if n > 0:
        bus[i : i + n] += x[:n, None] * np.sqrt([1 - pan, 1 + pan])


def band(x, lo, hi):
    return signal.sosfilt(
        signal.butter(2, [lo, hi], fs=SR, btype="bandpass", output="sos"), x
    )


def grain(t, lo, hi):
    x = band(rng.standard_normal(len(t)), lo, hi)
    return x / np.std(x)


def hz(note):
    return 440 * 2 ** ((note - 69) / 12)


def gate(t, attack, release):
    return np.minimum(t / attack, 1) * np.clip((t[-1] - t) / release, 0, 1)


def kick(at, vel=1):
    t = time(0.38)
    p = tau * (48 * t + 1.66 * (1 - np.exp(-53 * t)) + 0.34 * (1 - np.exp(-360 * t)))
    body = np.sin(p) * np.exp(-11 * t) + 0.18 * grain(t, 1000, 6900) * np.exp(-310 * t)
    add(drums, at, 0.86 * vel * np.tanh(1.95 * body) * gate(t, 0.00045, 0.055))
    i = round(at * SR)
    duck[i : i + len(t)] *= 1 - 0.88 * vel * np.exp(-12 * t)


def snare(at, vel=1):
    t = time(0.31)
    skin = np.sin(tau * (182 * t + 0.42 * (1 - np.exp(-130 * t)))) * np.exp(-34 * t)
    crack = grain(t, 1250, 9700) * np.exp(-26 * t)
    add(
        drums,
        at,
        vel * 0.59 * np.tanh(1.3 * skin + 0.9 * crack) * gate(t, 0.00025, 0.06),
    )
    for j in range(3):
        clap = grain(t, 860, 3400) * np.exp(-(58 if j < 2 else 17) * t)
        add(drums, at + 0.008 * j, vel * clap * 0.115, (-0.5, 0, 0.5)[j])
    add(space, at, vel * 0.32 * crack)


def hat(at, vel, opened=False):
    t = time(0.26 if opened else 0.105)
    x = grain(t, 5900 + rng.random() * 1900, 15900)
    for f in (4451, 6780, 8089, 11311):
        x += 0.21 * np.sin(tau * f * t)
    add(
        drums,
        at,
        x * gate(t, 0.0007, 0.02) * np.exp(-(17 if opened else 58) * t) * vel * 0.114,
        rng.uniform(-0.6, 0.6),
    )


def bass(at, note, duration, level=1):
    t = time(duration)
    p = tau * hz(note) * (t + 0.0007 * np.sin(tau * 3 * t))
    x = (
        np.sin(p)
        + 0.33 * np.sin(2 * p + 0.24)
        + 0.19 * np.sin(3 * p + 0.35)
        + 0.12 * np.sin(p * 4.02)
    )
    x = np.tanh(1.55 * x) * gate(t, 0.012, 0.066) * (0.54 + 0.46 * np.exp(-7 * t))
    add(music, at, x * 0.65 * level)


def key(at, note, duration, level, pan, lead=False):
    """Detuned tines with a hammered onset, inharmonic partials and a short stereo throw."""
    t = time(duration)
    f = hz(note)
    p = tau * f * t + 0.012 * np.sin(33 * t)
    tone = 0
    for detune in (0.9983, 1.0017):
        a = p * detune
        ring = (1.68 if lead else 0.9) * np.exp(-13 * t) * np.sin(2.005 * a)
        tone += 0.5 * (
            np.sin(a + ring)
            + 0.33 * np.sin(2.002 * a)
            + 0.17 * np.sin(3.008 * a) * np.exp(-6 * t)
            + 0.13 * np.sin(5.031 * a) * np.exp(-10 * t)
        )
    tone += grain(t, 550, 4500) * np.exp(-92 * t) * 0.092
    x = (
        np.tanh(tone * 1.14)
        * gate(t, 0.003, 0.17 * duration)
        * np.exp(-t * (2.95 if lead else 1.65))
    )
    x *= level
    add(music, at, x, pan)
    add(space, at, x * 0.78, pan)
    if lead:
        add(music, at + 0.375, x * 0.23, -0.52)
        add(music, at + 0.75, x * 0.088, 0.55)


def chord(at, notes, length, vel):
    for i, n in enumerate(notes):
        key(at + i * 0.006, n, length, 0.137 * vel, (-0.5, 0.5, -0.25, 0.25, 0)[i])


def sweep(end, duration, level):
    t = time(duration)
    x = (
        grain(t, 440, 6300)
        * np.exp((t - duration) * 6 / duration)
        * gate(t, 0.01, 0.004)
    )
    add(drums, end - duration, level * x)


# F sharp minor: cold open, tightening subdivisions, then a stop on "boss".
minor = [54, 57, 61, 64, 68]
major = [50, 57, 61, 64, 66]
kick(0)
snare(0, 0.69)
bass(0, 30, 1.36)
chord(0, minor, 1.55, 1.55)
for i, n in enumerate([73, 69, 66]):
    key(0.27 + i * 0.25, n, 0.46, 0.205, 0.15, True)
for at in [1.5, 2, 2.25, 2.375]:
    hat(at, 0.86)
    snare(at, 0.31)
sweep(2.5, 1.08, 0.14)
kick(1.5)
chord(1.5, [49, 56, 59, 65, 68], 0.96, 1.15)
bass(1.5, 25, 0.92)
kick(2.5)
snare(2.5, 1.12)
chord(2.5, minor, 0.36, 1.64)
bass(2.5, 30, 0.38)
sweep(4, 0.15, 0.13)

# Two-step. Skip the second downbeat, swing the sixteenths, vary the ghost hits.
progression = [
    (30, minor, [73, 69, 66, 68]),
    (26, major, [73, 69, 64, 66]),
    (33, [52, 57, 61, 64, 71], [76, 73, 69, 71]),
    (28, [52, 56, 59, 63, 66], [71, 68, 64, 61]),
    (26, major, [78, 76, 73, 69]),
    (28, [52, 56, 59, 64, 66], [76, 71, 68, 69]),
]
for bar, (root, notes, melody) in enumerate(progression):
    base = 4 + 2 * bar

    def step(i):
        return base + i * 0.125 + 0.021 * (i % 2)

    for i in [0, 6, 9, 14] if bar % 2 == 0 else [0, 3, 7, 10]:
        kick(step(i), 1 if i == 0 else 0.84)
    for i in (4, 12):
        snare(step(i) + 0.004, 0.92)
    for i in [3, 10, 15] if bar % 2 == 0 else [2, 9, 14]:
        snare(step(i), rng.uniform(0.11, 0.29))
    for i in range(16):
        if i % 2 == 0 or rng.random() > 0.48:
            hat(
                step(i) + rng.uniform(0, 0.005),
                (0.42, 0.26, 0.88, 0.36)[i % 4],
                i in (6, 14),
            )
    for i, d, n in (
        (0, 0.58, root),
        (5, 0.29, root + 12),
        (8, 0.37, root),
        (11, 0.28, root + 7),
        (14, 0.21, root),
    ):
        bass(step(i), n, d, 0.95 if n == root else 0.65)
    if bar < 4:
        for i, v in ((0, 1.1), (3, 0.78), (7, 0.68), (10, 1), (14, 0.6)):
            chord(step(i), notes, 0.35, v)
    else:
        chord(base, notes, 1.96, 1.36)
        chord(base + 0.88, [n + 12 for n in notes], 1.12, 0.51)
    for i, n in zip((0, 3, 6, 11) if bar % 2 == 0 else (2, 5, 8, 12), melody):
        key(step(i), n, 0.64, 0.227, -0.06, True)
    if bar in (1, 3, 5):
        sweep(base + 2, 0.45, 0.086)

# Last two bars: drums fall away and the opening motif resolves into A major.
chord(16, major, 1.83, 0.88)
for i, n in enumerate([73, 69, 66]):
    key(16.22 + i * 0.325, n, 0.82, 0.162, 0.09, True)
sweep(18, 0.76, 0.045)
kick(18, 0.64)
bass(18, 33, 1.33, 0.68)
chord(18, [45, 52, 59, 61, 64], 1.89, 1.44)
key(18, 69, 1.93, 0.245, 0.08, True)

# Diffuse stereo room, a little drum saturation, and a hard cut before the drop.
t = time(1.47)
for ch in range(2):
    ir = grain(t, 370, 6100) * np.exp(-4.2 * t) * gate(t, 0.055, 0.22)
    ir /= np.linalg.norm(ir)
    wet = signal.fftconvolve(space[:, ch], ir)[: len(clock)]
    music[:, ch] += 0.39 * wet
mix = np.tanh(drums * 1.18) + music * duck[:, None]
mix = signal.sosfilt(
    signal.butter(2, 29, btype="highpass", fs=SR, output="sos"), mix, axis=0
)
mix = np.tanh(mix * 1.09) * 0.817
mix *= np.clip((20 - clock[:, None]) / 0.57, 0, 1) ** 1.5
mix *= np.maximum(
    np.clip((2.8 - clock) / 0.032, 0, 1), np.clip((clock - 3.85) / 0.09, 0, 1)
)[:, None]
path = Path(sys.argv[1])
path.mkdir(parents=True, exist_ok=True)
wavfile.write(path / "score.wav", SR, (mix * 32767).astype("<i2"))
