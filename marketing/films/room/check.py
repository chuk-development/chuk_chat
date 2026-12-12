"""Decode the delivery files, check A/V timing and create silent copies locally."""
import json
from pathlib import Path
import subprocess as sp
import sys
from picture import edit


def inspect(path):
    report = sp.check_output(["ffprobe", "-loglevel", "error", "-show_streams",
                              "-of", "json", path])
    return json.loads(report)["streams"]


def check(root, name):
    _, fps, frames = edit(name)
    total = frames + round(2.8 * fps)
    (root / "ohne-musik").mkdir(exist_ok=True)
    for w, h in ((1080, 1920), (1920, 1080)):
        src = root / f"{name}-{w}x{h}.mp4"
        mute = root / "ohne-musik" / src.name
        v, a = inspect(src)
        if (v["width"], v["height"], v["codec_name"], v["pix_fmt"], int(v["nb_frames"])) != (
                w, h, "h264", "yuv420p", total):
            raise ValueError(f"{src} has the wrong video format or frame count")
        if a["codec_name"] != "aac" or a["channels"] != 2 or a["sample_rate"] != "48000":
            raise ValueError(f"{src} needs stereo AAC at 48 kHz")
        if any(abs(float(track["duration"])-total/fps) > 1/fps for track in (v, a)):
            raise ValueError(f"{src} has a timing mismatch")
        sp.run(["ffmpeg", "-v", "error", "-xerror", "-threads", "2", "-i", src,
                "-f", "null", "-"], check=True)
        sp.run(["ffmpeg", "-v", "error", "-y", "-i", src, "-c:v", "copy", "-an",
                "-movflags", "+faststart", mute], check=True)
        video, = inspect(mute)
        if int(video["nb_frames"]) != total:
            raise ValueError(f"Incomplete silent copy of {src}")
        print(src, total, "frames", total/fps, "seconds", flush=True)


if __name__ == "__main__":
    for film in sys.argv[2:]:
        check(Path(sys.argv[1]), film)
