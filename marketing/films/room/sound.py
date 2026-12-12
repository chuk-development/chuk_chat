"""Stereo music and location sound edits for the films."""
from pathlib import Path
import subprocess as sp
import sys

import numpy as np
from scipy.signal import butter, sosfilt
from picture import edit

RATE = 48000


def clip(number, start, duration, level, *, effect=False):
    key = f"{number}.wav" if effect else f"{number}.mp3"
    src = Path("audio") / key
    src.parent.mkdir(exist_ok=True)
    if not src.exists():
        kind = "active_storage/sfx" if effect else "music"
        url = f"https://assets.mixkit.co/{kind}/{number}/{key}"
        sp.run(["curl", "-fsSL", "--retry", "3", url, "-o", str(src)+".part"], check=True)
        Path(str(src)+".part").rename(src)
    raw = sp.check_output(["ffmpeg", "-v", "error", "-ss", str(start), "-i", src,
                           "-t", str(duration), "-ar", str(RATE), "-ac", "2", "-f", "f32le", "-"])
    data = np.frombuffer(raw, dtype="<f4").reshape(-1, 2)
    return data * (10**(level/20) / np.sqrt(np.mean(data**2)))


def curve(t, *points):
    return np.interp(t, *zip(*points))[:, None]


def low(data, cutoff):
    return sosfilt(butter(3, cutoff, fs=RATE, output="sos"), data, axis=0)


def mix(film):
    _, fps, frames = edit(film)
    end = frames / fps
    dur = end + 2.8
    t = np.arange(round(dur * RATE)) / RATE
    amb = np.zeros((len(t), 2))

    def place(number, at, length, level, fade, offset=0):
        s = clip(number, offset, length, level, effect=True)
        i = round(at * RATE)
        a = np.arange(len(s)) / RATE
        amb[i:i+len(s)] += s * curve(a, (0, 0), (fade, 1),
                                     (len(s)/RATE-fade, 1), (len(s)/RATE, 0))

    if film == "train":
        # Cut the pulse as the passenger looks up. Only the carriage is audible.
        music = clip(184, 16.04, dur, -18)
        music *= curve(t, (0, .92), (4.78, .92), (4.90, 0), (7.94, 0),
                       (8.04, 1), (17.38, 1), (19.92, 0))
        place(1636, 0, end, -25, .26, 2)
        place(3021, 11.96, 6.36, -24, .93, 2.8)
        amb *= curve(t, (4.76, 1), (4.95, .38), (7.84, .38), (8.20, .84))
    elif film == "draft":
        # Resolve the piano on the brand. Bring the keyboard close between lines.
        music = clip(614, 102.96, dur, -17)
        music *= curve(t, (0, .38), (1.3, .92), (3.67, .92), (3.8, .36),
                       (5.14, .36), (5.39, .87), (13.81, .87), (14.31, .48),
                       (15.27, .48), (15.67, 1), (end, 1), (dur, .80))
        place(1391, .05, 2.93, -28, .10, 1.1)
        place(1391, 3.78, 1.43, -22, .05, 5.2)
        place(1391, 9.45, 3.37, -27, .07, 8.4)
        place(1391, 15.41, 1.55, -26, .07, 6.5)
    elif film == "choice":
        # Cut on the kick, leave six beats for the underwater answer.
        music = clip(371, 29.535, dur, -17)
        music *= curve(t, (5.45, 1), (5.54, 0), (8.27, 0), (8.32, 1),
                       (13.1, 1), (14.84, 0))
        place(1133, .06, .35, -22, .005)
        place(1433, 1.37, 1.3, -26, .01)
        place(1133, 2.73, .35, -22, .005)
        place(1181, 4.67, .92, -22, .10)
        place(1209, 5.47, 2.88, -27, .09)
    elif film == "vows":
        # The piano opens up on the laugh. One shutter marks the posed portrait.
        music = clip(148, 42.12, dur, -18)
        music *= curve(t, (0, 0), (1.5, 1), (9.5, 1), (11.4, .58),
                       (12.6, .58), (13.22, 1.08), (20.6, 1), (dur-.08, 0))
        place(1195, 0, dur, -29, .45, 1)
        place(1133, 2.86, .35, -22, .005)
    elif film == "water":
        # At the waterline the microphone and the score go under together.
        music = clip(593, 101.95, dur, -17)
        wet = curve(t, (10.4, 0), (10.61, 1), (15.83, 1), (16.15, .55),
                    (16.65, 1), (18.55, 1), (18.93, 0))
        music = music * (1-wet) + low(music, 300) * wet * .44
        place(1195, 0, dur, -25, .16, 2)
        place(1181, 1.8, 8.95, -25, .85)
        amb *= 1-.97*wet
        place(1209, 10.44, 4.93, -28, .23)
        place(1209, 14.66, 4.37, -29, .74)
        place(1181, 18.42, 4.75, -26, .44, 3.8)
    else:
        # Eight-beat pickup. Let the moving projection outlast the kick.
        music = clip(471, 42.596, dur, -17)
        dry = curve(t, (19.34, 1), (19.49, .08), (23.12, .08), (23.24, 1))
        music = music * dry + low(music, 560) * (1-dry) * .52
        music *= curve(t, (0, 0), (.10, 1), (end+.19, 1), (end+.44, 0))
        # Print the last hit into a short stereo delay on the brand cut.
        hit = music[round(end*RATE):round((end+.44)*RATE)].copy()
        for i in range(1, 5):
            pos = round((end+i*60/124)*RATE)
            music[pos:pos+len(hit)] += hit * (.44**i) * ([1, .6] if i%2 else [.6, 1])
    audio = (music+amb) * curve(t, (0, 0), (.04, 1), (dur-1.08, 1), (dur-.03, 0))
    sp.run(["ffmpeg", "-v", "error", "-y", "-f", "f32le", "-ac", "2", "-ar", str(RATE),
            "-i", "-", "-af", "loudnorm=I=-15:TP=-1.7:LRA=11", "-ar", str(RATE),
            "-c:a", "aac", "-b:a", "256k", f"{film}/mix.m4a"],
           input=audio.astype("<f4").tobytes(), check=True)


if __name__ == "__main__":
    for film in sys.argv[1:]:
        mix(film)
