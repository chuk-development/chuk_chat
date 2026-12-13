"""Conform the camera plates on dps. All in-points are relative to the selected takes."""

from pathlib import Path
import json
import subprocess as sp
import sys

FPS = 25
# Start, reel and take, optional offset (seconds), landscape punch-in.
SHORT = "--there" in sys.argv
NAME = "There" if SHORT else "Sixty"
ROOT = Path("sixty") / "short" if SHORT else Path("sixty")
CUT = (
    [
        (0, None),
        (2.24, "spin", 2, 0, 1.32),
        (3.52, "spin", 5),
        (4.16, "spin", 4, 0, 1.24),
        (4.80, "spin", 3),
        (6.08, None),
        (9.92, "spin", 7),
        (12.00, "tick", 6, 0.34),
        (14.08, None),
        (19.84, None),
    ]
    if SHORT
    else [
        (0, None),
        (3.24, "tick", 0),
        (4.12, "tick", 1),
        (4.64, "tick", 3),
        (5.16, "tick", 4),
        (6.36, "tick", 5),
        (7.40, "beans", 1),
        (8.28, "beans", 2),
        (9.08, "beans", 4),
        (9.96, "beans", 5),
        (11.32, "spin", 3),
        (12.32, "spin", 5),
        (13.4, "spin", 4),
        (14.32, "spin", 2),
        (15.28, "spin", 6),
        (16.40, "beans", 3),
        (17.56, "beans", 7),
        (18.96, "tick", 6),
        (20.52, "spin", 7),
        (22.04, "spin", 1),
        (23.32, "spin", 8),
        (25.24, "beans", 8),
        (29.24, "beans", 2, 0.16, 1.52),
        (29.64, "beans", 3, 0.5, 1.48),
        (30.04, "beans", 4, 0.32, 1.73),
        (30.44, "beans", 5, 0.8, 1.47),
        (30.84, "beans", 6),
        (31.64, "spin", 0),
        (32.04, "beans", 1, 0.84, 1.72),
        (32.32, "tick", 5, 1.36, 1.84),
        (32.56, "beans", 4, 0.56, 1.87),
        (32.76, "beans", 5, 0.34, 1.88),
        (32.96, "beans", 6, 1.32, 1.52),
        (33.16, "spin", 6, 0.15, 1.56),
        (33.40, "beans", 7, 0.48, 1.46),
        (33.72, "beans", 8, 4, 1.12),
        (34.92, None),
        (41.20, None),
    ]
)
FRAMES = round(CUT[-1][0] * FPS)
SOURCE = {
    k: json.loads(Path(__file__).with_name(k + ".json").read_text())
    for k in ("tick", "beans", "spin")
}


def conform(w):
    h = 1080 if w == 1920 else 1920
    target = ROOT / str(w)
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
        off = take[1] if len(take) > 1 else 0
        if off + n / FPS > shot["duration"] + 0.001:
            raise ValueError(f"Unreviewed footage in {src} at {i}")
        if dst.exists() and dst.stat().st_size == w * h * 3 * n:
            continue
        dims = sp.check_output(
            [
                "ffprobe",
                "-v",
                "error",
                "-select_streams",
                "v:0",
                "-show_entries",
                "stream=width,height",
                "-of",
                "csv=p=0",
                src,
            ]
        )
        iw, ih = map(int, dims.decode().strip().split(","))
        zoom = take[2] if len(take) > 2 else shot.get("zoom", 1)
        if w == 1080:
            zoom = min(1.12, zoom)
        ch = round(ih / (zoom * 2)) * 2
        cw = round(ch * w / h / 2) * 2
        x = shot["x"]
        y = shot.get("y", 0.5)
        dx = shot.get("x2", x) - x
        crop = f"crop={cw}:{ch}:'iw*({x}+({dx})*n/{n - 1})-ow/2':ih*{y}-oh/2"
        vf = (
            f"fps=25,{crop},scale={w}:{h}:flags=lanczos,eq=contrast=1.04:saturation=1.08:gamma=1.055,"
            "colorbalance=rs=-.012:bs=.018:rh=.024:bh=-.03,format=bgr24"
        )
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
        if dst.stat().st_size != w * h * 3 * n:
            raise ValueError(f"Incomplete shot {i}: {src}")
        print(w, i, src, n, flush=True)


if __name__ == "__main__":
    conform(int(sys.argv[1]))
