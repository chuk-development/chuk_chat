"""52 s, 48 kHz stereo. Run in the directory containing the score and voice takes."""

from pathlib import Path
import subprocess as sp
import sys
import numpy as np
from scipy.signal import butter, sosfilt
import soundfile as sf

RATE = 48000
length = 52
out = np.zeros((length * RATE, 2))
rng = np.random.default_rng(815)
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


# A cut in the orchestral cadence creates room for the unaccompanied greeting.
fetch("figaro.ogg", score)
music = cue("figaro.ogg", 194.48, 29.52, -17.8)
muffle = envelope(music, [(0, 0), (24.14, 0), (26.42, 0.84), (28.92, 0.94), (29.51, 1)])
music = music * (1 - muffle) + shape(music, 490) * muffle * 0.55
music *= envelope(
    music, [(0, 1.8), (4.5, 1.8), (8, 1), (24, 1), (29.2, 0.56), (29.50, 0)]
)
at(2.80, music, 0.095)
at(36, cue("figaro.ogg", 224, 15.92, -16.3), 0.018)
alternate = "--no-score" in sys.argv
if alternate:
    out.fill(0)

# A needle, a few vinyl ticks and quiet room tone return after the last chord.
noise = rng.normal(size=out.shape)
noise = rms(shape(noise, 3900), -54)
for sample in rng.integers(10, len(out) - 50, 520):
    noise[sample : sample + 40] += rng.normal(0, 0.026) * np.exp(
        -np.arange(40)[:, None] / 7
    )
at(0, noise, 0.06)
at(0.08, cue(701, 0, 0.32, -29))
for time, take in [(0.18, "frage"), (33.38, "hallo"), (34.15, "vermisst")]:
    voice = cue(f"{take}.wav", 0, 3, -18)
    clean = shape(shape(voice, 130, "highpass"), 5300 if take == "frage" else 4100)
    at(time, clean)
    at(time + 0.064, shape(clean, 1800) * 0.083, 0.03, -0.33)

# Hard sync points, including the match from the clock to the train and flour clap.
for n, t, offset, duration, db, fade, pan in [
    (1059, 2.52, 0, 1.6, -28, 0.04, -0.2),
    (3021, 3.8, 3.1, 1.54, -23, 0.21, 0.23),
    (1391, 5.75, 4.7, 1.64, -23, 0.05, -0.2),
    (1102, 8.52, 2.08, 1.64, -28, 0.14, 0.2),
    (1490, 9.95, 0, 1.26, -23, 0.14, 0),
    (134, 11.94, 0.09, 1, -23, 0.03, -0.1),
    (1345, 13.07, 0.04, 1.78, -23, 0.1, 0.2),
    (1330, 13.23, 2, 1.65, -26, 0.10, 0),
    (134, 14.74, 2.98, 1.08, -25, 0.06, -0.17),
    (934, 17.74, 0.06, 1.9, -28, 0.1, 0.2),
    (1393, 20.56, 0.04, 1.45, -26, 0.1, 0),
    (1391, 24.76, 1.1, 1.77, -24, 0.06, -0.2),
    (1063, 28.55, 0.14, 1.21, -25, 0.04, 0),
    (1356, 29.72, 0.04, 1.85, -27, 0.08, 0.23),
    (1391, 38.94, 1.73, 0.63, -23, 0.06, -0.14),
    (1490, 41.23, 0.09, 1, -25, 0.09, 0.18),
    (1345, 41.80, 0.28, 0.7, -27, 0.05, 0),
    (934, 42.34, 0, 1.7, -30, 0.065, 0),
]:
    at(t, cue(n, offset, duration, db), fade, pan)

# Short resonant thump timed to the two palms meeting.
t = np.arange(RATE // 2) / RATE
hit = 0.27 * np.sin(2 * np.pi * (51 * t + 5 * (1 - np.exp(-58 * t)))) * np.exp(
    -12 * t
) + rng.normal(0, 0.23, len(t)) * np.exp(-39 * t)
at(10.64, np.stack([hit, hit], axis=1), 0.002)
output = "ohne-orchester.m4a" if alternate else "unter-uns.m4a"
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
