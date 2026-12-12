"""Conform the UHD camera originals to separate landscape and portrait edits."""
from pathlib import Path
import json
import subprocess as sp
import sys


def run(*args):
    sp.run(["ffmpeg", "-v", "error", "-nostdin", "-y", "-threads", "2",
            "-filter_threads", "2", *args], check=True)


def edit(name):
    shots = json.loads(Path(__file__).with_name(name + ".json").read_text())
    fps = 30 if name == "vows" else 25
    return shots, fps, sum(round(s["duration"] * fps) for s in shots)


def picture(name, vertical):
    shots, fps, frames = edit(name)
    w, h = (1080, 1920) if vertical else (1920, 1080)
    folder = Path(name)
    work = folder / str(w)
    work.mkdir(parents=True, exist_ok=True)
    for i, s in enumerate(shots):
        reel = s.get("reel", name)
        index = s.get("shot", i)
        if reel != name:
            # The 15-second cut shares takes and follows a shorter section of each pan.
            take = edit(reel)[0][index]
            speed = (take["x2"] - take["x"]) / take["duration"]
            x = take["x"] + s["offset"] * speed
            s = dict(take, start=take["start"] + s["offset"], duration=s["duration"],
                     x=x, x2=x + s["duration"] * speed)
        source = Path(reel) / s["file"]
        source.parent.mkdir(exist_ok=True)
        if not source.exists():
            sp.run(["curl", "-fLSs", "--retry", "3", s["url"], "-o", str(source)+".part"], check=True)
            Path(str(source)+".part").rename(source)
        size = sp.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0",
                                "-show_entries", "stream=width,height", "-of", "csv=p=0", source])
        if size.strip() != b"3840,2160":
            raise ValueError(f"{source} must be UHD")
        n = round(s["duration"] * fps)
        zoom = 1 if vertical else s.get("zoom", 1)
        ch = round(1080 / zoom) * 2
        cw = round(ch * w / h / 2) * 2
        x, y = s["x"], s.get("y", .5)
        dx = s.get("x2", x) - x
        # Track the subject in source coordinates before downsampling.
        crop = f"crop={cw}:{ch}:'iw*({x}+({dx})*n/{n-1})-ow/2':ih*{y}-oh/2"
        if reel == "draft":
            gamma = 1.36 if index == 1 else 1.12
            grade = f"eq=gamma={gamma}:contrast=1.05:saturation=1.07"
        elif reel == "train":
            grade = "eq=gamma=1.05:contrast=1.04:saturation=0.93"
        elif reel == "dance":
            g = 1.17 if index in (0, 5, 6, 7) else 1.05
            grade = f"eq=gamma={g}:saturation=1.05:contrast=1.025"
        elif reel == "vows":
            grade = "eq=gamma=1.06:saturation=0.93,colorbalance=rm=0.025:bm=-0.035"
        else:
            grade = "eq=contrast=1.06:saturation=1.13,colorbalance=rs=-0.025:bs=0.024"
        vf = f"fps={fps},{crop},scale={w}:{h}:flags=lanczos,setsar=1,{grade},format=yuv420p"
        run("-ss", str(s["start"]), "-i", source, "-an", "-frames:v", str(n),
            "-vf", vf, "-c:v", "libx264", "-threads", "3", "-preset", "veryfast",
            "-crf", "12", work / f"{i}.mp4")
    listing = work / "list.txt"
    listing.write_text("".join(f"file '{i}.mp4'\n" for i in range(len(shots))))
    bed = work / "picture.mp4"
    run("-f", "concat", "-safe", "0", "-i", listing, "-c", "copy", bed)
    actual = int(sp.check_output(["ffprobe", "-v", "error", "-show_entries",
                                  "stream=nb_frames", "-of", "csv=p=0", bed]))
    if actual != frames:
        raise ValueError(f"{bed} has {actual} frames, expected {frames}")
    print(bed, actual, fps, flush=True)


if __name__ == "__main__":
    for film in sys.argv[1:]:
        for portrait in (False, True):
            picture(film, portrait)
