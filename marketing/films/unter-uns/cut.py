"""Conform each camera angle once, including all the short reprieves in the coda."""

from pathlib import Path
import json
import subprocess as sp
import sys

# Cut time in seconds, reel, take, optional source offset and framing override.
CUT = [
    (0, None),
    (2.80, "work", 0),
    (4.12, "work", 1, 0.52),
    (5.00, "work", 2),
    (5.88, "work", 3),
    (7.36, "work", 4),
    (8.68, "work", 5),
    (10.32, "bread", 0),
    (12.00, "bread", 1),
    (13.48, "bread", 2),
    (14.80, "bread", 3),
    (16.40, "bread", 4),
    (18.28, "bread", 5, 0, 1.36),
    (20.56, "papa", 0),
    (22.96, "papa", 1),
    (24.88, "papa", 2),
    (26.76, "papa", 0, 2.16, 1.64),
    (28.72, "papa", 3),
    (29.84, "papa", 4),
    (32.20, "papa", 5, -0.8),
    (34.08, "papa", 1, 12.2, 1.1),
    (36.00, "papa", 6, 0.08),
    (38.20, "papa", 1, 14.2, 1.35),
    (39.00, "work", 3, 1.48, 1.65),
    (39.52, "work", 4, 1.33, 1.32),
    (40.04, "work", 6, 0.72),
    (41.56, "bread", 0, 0.04, 1.7),
    (42.00, "bread", 2, 0.92, 1.72),
    (42.40, "bread", 4, 1.3, 1.54),
    (42.92, "bread", 5, 0.76, 1.82),
    (44.24, "papa", 5, 1.32, 1.68),
    (45.72, "work", 0, 1, 1.8),
    (46.44, None),
    (52.00, None),
]
FPS = 25
FRAMES = round(CUT[-1][0] * FPS)
SOURCE = {
    k: json.loads(Path(__file__).with_name(k + ".json").read_text())
    for k in ("work", "bread", "papa")
}


def conform(w):
    h = 1080 if w == 1920 else 1920
    target = Path("unter-uns") / str(w)
    target.mkdir(exist_ok=True, parents=True)
    for i, (entry, after) in enumerate(zip(CUT, CUT[1:])):
        start, reel, *take = entry
        if not reel:
            continue
        shot = SOURCE[reel][take[0]]
        src = Path(reel) / shot["file"]
        if not src.is_file():
            src.parent.mkdir(exist_ok=True)
            sp.run(
                [
                    "curl",
                    "-fsSL",
                    "--retry",
                    "3",
                    shot["url"],
                    "-o",
                    str(src) + ".part",
                ],
                check=True,
            )
            Path(str(src) + ".part").rename(src)
        n = round((after[0] - start) * FPS)
        dst = target / f"{i}.rgb"
        expected = n * w * h * 3
        if dst.exists() and dst.stat().st_size == expected:
            continue
        off = take[1] if len(take) > 1 else 0
        zoom = take[2] if len(take) > 2 else shot.get("zoom", 1)
        if w == 1080:
            zoom = min(1.12, zoom)
        ch = round(1080 / zoom) * 2
        cw = round(ch * w / h / 2) * 2
        x = shot["x"]
        y = shot.get("y", 0.5)
        if reel == "bread" and take[0] == 5:
            y = 0.37
        if reel == "papa" and take[0] == 1 and off > 10:
            x = 0.548
        dx = shot.get("x2", x) - shot["x"] if not off else 0
        crop = f"crop={cw}:{ch}:'iw*({x}+({dx})*n/{n - 1})-ow/2':ih*{y}-oh/2"
        grade = (
            "eq=contrast=1.05:saturation=1.10:gamma=1.04,"
            "colorbalance=rs=-.012:bs=.016:rh=.024:bh=-.03"
        )
        if reel == "papa" and take[0] == 1:
            grade = (
                "eq=contrast=1.04:saturation=.83:gamma=1.1,colorbalance=rm=.06:bm=-.07"
            )
        vf = f"fps=25,{crop},scale={w}:{h}:flags=lanczos,{grade},format=bgr24"
        sp.run(
            [
                "ffmpeg",
                "-loglevel",
                "error",
                "-y",
                "-threads",
                "3",
                "-filter_threads",
                "2",
                "-ss",
                str(shot["start"] + off),
                "-i",
                src,
                "-an",
                "-vf",
                vf,
                "-frames:v",
                str(n),
                "-threads",
                "1",
                "-f",
                "rawvideo",
                dst,
            ],
            check=True,
        )
        if dst.stat().st_size != expected:
            raise ValueError(
                f"{src}: shot {i}, expected {n}, got {dst.stat().st_size // (w * h * 3)}"
            )
        print(w, i, src, n, flush=True)


if __name__ == "__main__":
    conform(int(sys.argv[1]))
