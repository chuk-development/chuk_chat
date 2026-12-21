"""Measure sync on the decoded file, using the recorded transients."""

from pathlib import Path
import subprocess as sp
import sys
import numpy as np
from scipy import signal

master = Path(__file__).parent / "renders/Chuk-Chat-Mist.mp4"
file = Path(sys.argv[1]) if len(sys.argv) > 1 else master
sr = 22050
pcm = sp.check_output(
    [
        "ffmpeg",
        "-v",
        "error",
        "-i",
        str(file),
        "-vn",
        "-ar",
        str(sr),
        "-ac",
        "1",
        "-f",
        "f32le",
        "-",
    ]
)
x = np.frombuffer(pcm, "<f4")
freq, t, stft = signal.stft(x, sr, nperseg=1024, noverlap=969)
flux = np.maximum(0, np.diff(np.log1p(120 * np.abs(stft[freq > 2300])), axis=1)).sum(
    axis=0
)
peaks = t[signal.find_peaks(flux, distance=28, prominence=np.percentile(flux, 74))[0]]
accents = np.array(
    [
        46,
        62,
        80,
        119,
        145,
        196,
        205,
        215,
        224,
        238,
        242,
        252,
        270,
        298,
        325,
        339,
        344,
        358,
        372,
        390,
        418,
        445,
        459,
        492,
        505,
        519,
        533,
        565,
        579,
        593,
        612,
        639,
        653,
        667,
        686,
        713,
        741,
        787,
    ]
)
offsets = []
for n in accents:
    hit = peaks[np.argmin(abs(peaks - n / 30))]
    ms = 1000 * (n / 30 - hit)
    print(f"{n:4}  nearest attack {hit:6.3f}s  offset {ms:+5.1f} ms")
    offsets.append(ms)
print("median absolute offset", round(np.median(np.abs(offsets)), 2), "ms")
if file.suffix == ".mp4":
    data = sp.check_output(
        [
            "ffmpeg",
            "-v",
            "error",
            "-xerror",
            "-threads",
            "3",
            "-i",
            str(file),
            "-vf",
            "scale=240:135,format=gray",
            "-an",
            "-f",
            "rawvideo",
            "-",
        ]
    )
    frames = np.frombuffer(data, np.uint8).reshape((-1, 135, 240))
    assert len(frames) == 842
    assert abs(len(x) / sr - len(frames) / 30) < 1 / 30
    change = np.abs(np.diff(frames.astype("int16"), axis=0)).mean(axis=(1, 2))
    print("largest visual edits", sorted((np.argsort(change)[-25:] + 1).tolist()))
