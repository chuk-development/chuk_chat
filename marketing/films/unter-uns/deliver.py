"""Mux the two mixes, decode each export, and check duration and all 1300 frames."""

import json
from pathlib import Path
import subprocess as sp
import sys
import zipfile
from cut import FPS, FRAMES

dest = Path(sys.argv[1])
dest.mkdir(exist_ok=True, parents=True)
files = []
for w, h in [(1920, 1080), (1080, 1920)]:
    for source, suffix in [("unter-uns", ""), ("ohne-orchester", "-ohne-orchester")]:
        size = f"{w}x{h}"
        path = dest / f"Unter-uns-{size}{suffix}.mp4"
        sp.run(
            [
                "ffmpeg",
                "-v",
                "error",
                "-y",
                "-i",
                f"picture-{size}.mp4",
                "-i",
                source + ".m4a",
                "-map",
                "0:v",
                "-map",
                "1:a",
                "-c",
                "copy",
                "-movflags",
                "+faststart",
                path,
            ],
            check=True,
        )
        video, audio = json.loads(
            sp.check_output(
                ["ffprobe", "-v", "error", "-show_streams", "-of", "json", path]
            )
        )["streams"]
        assert (
            video["width"],
            video["height"],
            video["codec_name"],
            video["pix_fmt"],
        ) == (w, h, "h264", "yuv420p")
        assert int(video["nb_frames"]) == FRAMES
        assert (audio["codec_name"], audio["channels"], int(audio["sample_rate"])) == (
            "aac",
            2,
            48000,
        )
        assert all(
            abs(float(s["duration"]) - FRAMES / FPS) < 0.04 for s in [video, audio]
        )
        sp.run(
            [
                "ffmpeg",
                "-xerror",
                "-v",
                "error",
                "-threads",
                "3",
                "-i",
                path,
                "-f",
                "null",
                "-",
            ],
            check=True,
        )
        print(path, video["duration"], video["nb_frames"], flush=True)
        files.append(path)
captions = dest / "Unter-uns.de.srt"
captions.write_text(Path(__file__).with_name(captions.name).read_text())
with zipfile.ZipFile(dest.with_suffix(".zip"), "w") as bundle:
    for path in [*files, captions]:
        bundle.write(path, path.name)
with zipfile.ZipFile(dest.with_suffix(".zip")) as bundle:
    assert bundle.testzip() is None
