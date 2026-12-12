"""Typeset the cuts and finish the HD masters. Run from the render folder."""
from pathlib import Path
import math
import subprocess as sp
import sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter
from picture import edit
from private import CUES, closing, dialogue

# Times are in seconds. A slash marks the portrait break. Heights are optical centres.
TITLES = {
    "choice": [
        (0, 1.4, "Post it.", .57, .58),
        (1.4, 2.76, "Share it.", .57, .58),
        (2.76, 4.16, "Go live.", .57, .58),
        (5.96, 8.21, "Or don’t.", .50, .48),
    ],
    "dance": [
        (.06, 1.53, "Who are you", .74, .66),
        (1.55, 3.87, "when no one’s/watching?", .74, .66),
        (19.69, 23.10, "That’s who privacy/is for.", .77, .67),
    ],
    "vows": [
        (.30, 3.98, "Everyone heard/our vows.", .80, .68),
        (8.95, 12.62, "What you whispered/next…", .79, .68),
        (16.05, 19.95, "That was just/for me.", .78, .68),
    ],
    "water": [
        (.40, 5.61, "Six seconds/on the wave.", .78, .69),
        (11.94, 15.71, "The rest is yours.", .51, .49),
    ],
}
PALETTE = {
    "draft": ("#18191a", "#e4e6e7"),
    "train": ("#18191a", "#fffcf4"),
    "choice": ("#171417", "#fff4e8"),
    "dance": ("#f0a3b8", "#280e23"),
    "water": ("#092729", "#f7f3e7"),
    "vows": ("#fbf2e4", "#341e1c"),
}


def artwork(folder):
    # Recolour the official paths, including the lettering inside the wordmark.
    import cairosvg
    repo = Path(__file__).resolve().parents[3]
    folder.mkdir(exist_ok=True, parents=True)
    for name, (_, ink) in PALETTE.items():
        for mark in ("logo", "wordmark"):
            svg = (repo / "assets" / (mark + ".svg")).read_text()
            cairosvg.svg2png(bytestring=svg.replace("#000000", ink).encode(),
                              output_width=1600, write_to=str(folder / f"{name}-{mark}.png"))
    font = repo / "marketing/videos/_lib/assets/fonts/Newsreader-Disp600.ttf"
    (folder / font.name).write_bytes(font.read_bytes())
    sans = repo / "marketing/videos/chuk-03-2am/assets/fonts/InterVariable.ttf"
    (folder / sans.name).write_bytes(sans.read_bytes())


def title(w, h, phrase, centre, large):
    lines = phrase.split("/") if w == 1080 else [phrase.replace("/", " ")]
    size = 156 if large else (94 if w == 1080 else 96)
    while True:
        font = ImageFont.truetype("art/Newsreader-Disp600.ttf", size)
        if max(map(font.getlength, lines)) < w * .81:
            break
        size -= 1
    # A soft exposure change follows the type. The original framing stays visible.
    mask = Image.new("L", (1, h))
    mask.putdata([round(109*math.exp(-.5*((y-centre*h)/(.15*h))**2)) for y in range(h)])
    img = Image.new("RGBA", (w, h), (10, 6, 8, 0))
    img.putalpha(mask.resize((w, h)))
    text = Image.new("L", (w, h))
    pen = ImageDraw.Draw(text)
    for i, line in enumerate(lines):
        dy = (i - (len(lines)-1)/2) * size * 1.02
        pen.text((w/2, h*centre+dy), line, font=font, anchor="mm", fill=255)
    shadow = text.filter(ImageFilter.GaussianBlur(radius=6)).point(lambda x: x*.55)
    img.paste((12, 8, 12, 255), (0, 3, w, h+3), shadow)
    img.paste((255, 249, 236, 255), (0, 0, w, h), text)
    return img


def card(name, w, h):
    img = Image.new("RGB", (w, h), PALETTE[name][0])
    width = 720 if w == 1080 else 770
    y = h//2 - (60 if w == 1080 else 0)
    for mark, size, offset in [("logo", width//4, -width//4-42), ("wordmark", width, 15)]:
        tile = Image.open(f"art/{name}-{mark}.png").convert("RGBA")
        tile.thumbnail((size, size), Image.Resampling.LANCZOS)
        img.paste(tile, ((w-tile.width)//2, y+offset), tile)
    return img


def finish(name, vertical):
    w, h = (1080, 1920) if vertical else (1920, 1080)
    _, fps, frames = edit(name)
    work = Path(name) / str(w)
    out = Path("out")
    out.mkdir(exist_ok=True)
    stem = f"{name}-{w}x{h}"
    silent = out / (stem + "-silent.mp4")
    args = ["ffmpeg", "-v", "error", "-nostdin", "-y", "-threads", "3",
            "-filter_complex_threads", "2", "-i", work / "picture.mp4"]
    graph = [f"[0:v]settb=AVTB,setpts=N/({fps}*TB)[p0]"]
    cues = CUES[name] if name in CUES else TITLES[name]
    for i, cue in enumerate(cues):
        a, b = cue[:2]
        png = work / f"text{i}.png"
        if name in CUES:
            dialogue(w, h, cue).save(png)
        else:
            line, y, vy = cue[2:]
            title(w, h, line, vy if vertical else y, name == "choice").save(png)
        args += ["-framerate", str(fps), "-loop", "1", "-i", png]
        fade = .13 if name == "dance" else .4
        if name == "choice":
            fade = .035 if i < 3 else .22
        if name in CUES:
            fade = .08 if name == "train" or i == 0 else .22
        graph += [
            f"[{i+1}:v]format=yuva420p,fade=in:st=0:d={fade}:alpha=1,"
            f"fade=out:st={b-a-fade}:d={fade}:alpha=1,trim=duration={b-a},"
            f"setpts=PTS+{a}/TB[title{i}]",
            f"[p{i}][title{i}]overlay=eof_action=pass:repeatlast=0[p{i+1}]",
        ]
    end = work / "end.png"
    (closing(w, h) if name in CUES else card(name, w, h)).save(end)
    args += ["-framerate", str(fps), "-loop", "1", "-i", end]
    n = len(cues)
    graph += [f"[{n+1}:v]trim=duration=2.8,format=yuv420p,setsar=1[end]",
              f"[p{n}][end]concat=n=2:v=1:a=0,fps={fps}[v]"]
    sp.run(args + ["-filter_complex", ";".join(graph), "-map", "[v]", "-an",
                   "-c:v", "libx264", "-threads", "3", "-preset", "fast", "-crf", "16",
                   "-maxrate", "18M", "-bufsize", "36M", "-pix_fmt", "yuv420p",
                   "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709",
                   "-movflags", "+faststart", silent], check=True)
    actual = int(sp.check_output(["ffprobe", "-v", "error", "-show_entries",
                                  "stream=nb_frames", "-of", "csv=p=0", silent]))
    if actual != frames + round(2.8*fps):
        raise ValueError(f"{silent} has {actual} frames, expected {frames+round(2.8*fps)}")
    sp.run(["ffmpeg", "-loglevel", "error", "-y", "-i", silent, "-i", f"{name}/mix.m4a",
            "-c", "copy", "-movflags", "+faststart", out / (stem+".mp4")], check=True)
    print(stem, actual, "frames", flush=True)


if __name__ == "__main__":
    if sys.argv[1] == "art":
        artwork(Path(sys.argv[2]))
    else:
        for film in sys.argv[1:]:
            for portrait in (False, True):
                finish(film, portrait)
