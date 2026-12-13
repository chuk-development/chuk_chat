"""Both films, 48 kHz stereo. Run in the directory containing the score and voice takes."""

from pathlib import Path
import subprocess as sp
import sys
import numpy as np
from scipy.signal import butter, sosfilt
import soundfile as sf

RATE = 48000
short = "--there" in sys.argv
length = 19.84 if short else 41.20
out = np.zeros((round(length * RATE), 2))
rng = np.random.default_rng(257)
score = "https://upload.wikimedia.org/wikipedia/commons/e/e2/Mozart%2C_The_Marriage_of_Figaro_%28overture%29.ogg"


def fetch(path, url):
    if not Path(path).exists():
        sp.run(["curl", "-fsSL", "--retry", "3", url, "-o", path], check=True)


def shape(data, cutoff, mode="lowpass"):
    return sosfilt(butter(3, cutoff, mode, fs=RATE, output="sos"), data, axis=0)


def rms(data, level):
    return data * (10 ** (level / 20) / np.sqrt((data**2).mean()))


def at(pos, src, ramp=0.012, pan=0):
    i = round(pos * RATE)
    n = min(len(src), len(out) - i)
    fade = min(round(ramp * RATE), n // 2)
    a = src[:n].copy()
    a *= [1 - max(pan, 0), 1 + min(pan, 0)]
    a[:fade] *= np.linspace(0, 1, fade)[:, None]
    a[-fade:] *= np.linspace(1, 0, fade)[:, None]
    out[i : i + n] += a


def cue(file, start, duration, level):
    if isinstance(file, int):
        Path("fx").mkdir(exist_ok=True)
        path = f"fx/{file}.wav"
        fetch(path, f"https://assets.mixkit.co/active_storage/sfx/{file}/{file}.wav")
    else:
        path = file
    raw = sp.check_output(
        [
            "ffmpeg",
            "-loglevel",
            "error",
            "-ss",
            str(start),
            "-i",
            path,
            "-t",
            str(duration),
            "-ac",
            "2",
            "-ar",
            str(RATE),
            "-f",
            "f32le",
            "-",
        ]
    )
    return rms(np.frombuffer(raw, "<f4").reshape(-1, 2), level)


def envelope(data, knots):
    times, gains = zip(*knots)
    return np.interp(np.arange(len(data)) / RATE, times, gains)[:, None]


alternate = "--no-score" in sys.argv


def long_mix():
    if not alternate:
        fetch("figaro.ogg", score)
        music = cue("figaro.ogg", 202, 22, -17)
        muffle = envelope(music, [(0, 0), (19.24, 0), (20.36, 0.63), (21.72, 1)])
        music = music * (1 - muffle) + shape(music, 525) * muffle * 0.51
        music *= envelope(
            music, [(0, 1.35), (8, 1), (19.44, 1), (21.74, 0.61), (21.99, 0)]
        )
        at(3.24, music, 0.058)
        at(29.24, cue("figaro.ogg", 228, 11.94, -16.3), 0.015)

    # Texture beneath the pauses on either side of the answer.
    noise = rms(shape(rng.normal(size=out.shape), 3200), -53)
    for sample in rng.integers(10, len(out) - 50, 350):
        noise[sample : sample + 40] += rng.normal(0, 0.026) * np.exp(
            -np.arange(40)[:, None] / 7
        )
    at(0, noise, 0.06)
    at(0.02, cue(701, 0, 0.32, -34))
    for pos, take in [(0.12, "secret"), (25.76, "sixty")]:
        voice = shape(cue(take + ".mp3", 0, 3.2, -18), 75, "highpass")
        at(pos, voice)
        at(pos + 0.054, shape(voice, 2230) * 0.044, 0.03, -0.21)

    # Synchronized points in the clock, press, coffee, storm and receipt sequence.
    for n, t, offset, duration, db, fade, pan in [
        (1059, 2.95, 0, 1.4, -26, 0.04, -0.2),
        (1063, 4.01, 0, 0.74, -25, 0.02, 0.22),
        (1102, 4.47, 0.05, 0.79, -24, 0.023, -0.1),
        (1391, 5.13, 4.7, 1.26, -26, 0.044, -0.1),
        (1490, 5.65, 0, 1.28, -25, 0.1, 0.18),
        (1817, 7.36, 51.25, 2.82, -29, 0.25, 0.07),
        (3179, 9.76, 0, 0.77, -25, 0.008, 0),
        (2826, 9.91, 0.54, 1.44, -24, 0.08, -0.14),
        (1296, 12.34, 0, 2.57, -20, 0.13, 0.06),
        (1345, 14.64, 0, 1.8, -22, 0.08, -0.15),
        (934, 16.75, 0, 1.86, -28, 0.04, 0.16),
        (1059, 18.86, 0, 1.6, -25, 0.04, -0.14),
        (1391, 20.44, 1.2, 2.57, -26, 0.09, 0.16),
        (1490, 22.64, 0.03, 1.59, -28, 0.12, -0.1),
        (2933, 25.16, 0, 0.95, -25, 0.016, 0),
        (934, 28.96, 0.52, 1.51, -29, 0.04, -0.21),
        (1817, 29.24, 50.61, 1.73, -27, 0.08, 0),
        (2826, 30.23, 0.38, 1.7, -23, 0.1, 0.18),
        (1345, 32.53, 0.014, 1.34, -25, 0.04, -0.09),
        (1791, 33.71, 0, 1.87, -28, 0.003, 0),
    ]:
        at(t, cue(n, offset, duration, db), fade, pan)

    click = cue(1063, 0.081, 0.099, -24)
    for i in range(1, 60):
        # Inverse of the cosine curve used by the order counter.
        t = 29.24 + 4.48 * np.arccos(1 - 2 * (i - 0.5) / 59) / np.pi
        at(t - 0.022, click, 0.007, 0.19 * np.sin(i * 0.72))


def short_mix():
    if not alternate:
        fetch("184.mp3", "https://assets.mixkit.co/music/184/184.mp3")
        music = cue("184.mp3", 16.04, 17.6, -17)
        music *= envelope(
            music,
            [
                (0, 1.04),
                (3.36, 1),
                (3.84, 0.17),
                (6.74, 0.47),
                (7.63, 0),
                (9.71, 0),
                (10.24, 0.23),
                (11.52, 0.36),
                (11.84, 1.16),
                (15.54, 1.12),
                (17.58, 0),
            ],
        )
        at(2.24, music, 0.02)
    at(0, rms(shape(rng.normal(size=out.shape), 3200), -57), 0.04)
    for pos, name in [(0.08, "question"), (9.92, "there")]:
        voice = shape(cue(name + ".mp3", 0, 3.8, -18), 75, "highpass")
        at(pos, voice)
        at(pos + 0.061, shape(voice, 2150) * 0.05, 0.03, 0.12)
    at(2.04, cue(1391, 0.84, 1.56, -24), 0.03, -0.21)
    at(3.43, cue(1296, 0.05, 1.94, -23), 0.18, 0.08)
    at(4.10, shape(cue(2826, 0.55, 1.74, -24), 910), 0.16, -0.1)
    at(5.58, cue(1391, 3.56, 0.54, -21), 0.018, 0.14)
    at(5.91, cue(3179, 0, 1.31, -29), 0.02)
    at(7.23, cue(1059, 0.26, 2.4, -32), 0.04, -0.2)
    at(11.25, shape(cue(1490, 0, 1.45, -32), 1240), 0.19, 0.1)


if short:
    short_mix()
else:
    long_mix()
output = "no-score.m4a" if alternate else ("there.m4a" if short else "sixty.m4a")
sf.write("edit.wav", out, RATE, subtype="FLOAT")
sp.run(
    [
        "ffmpeg",
        "-v",
        "error",
        "-y",
        "-i",
        "edit.wav",
        "-af",
        "loudnorm=I=-15:LRA=14:TP=-2",
        "-ar",
        "48000",
        "-c:a",
        "aac",
        "-b:a",
        "256k",
        output,
    ],
    check=True,
)
