#!/usr/bin/env python3
"""Runs on dps. Builds the brand film "Yours" from archive shots.

Usage: python3 dps_cut.py edit.json [landscape|vertical|both]
edit.json: {"dur": 60, "music": "07-chasing-horizons-62s.wav", "fade_out": 4,
  "shots": [{"id": ..., "file": <HD file name>, "t": start, "d": length,
             "x": 0.5 (vertical crop centre 0..1), "zoom": 1.0}],
  "texts": [{"a": start, "b": end, "s": "line"}], "end": start of end card}
CPU is capped (nice + 2 cores). Output: out/yours-<fmt>.mp4 and -nomusic.mp4.
"""
import json, os, subprocess, sys, time

W = os.path.dirname(os.path.abspath(__file__))
FMT = {"landscape": (1920, 1080), "vertical": (1080, 1920)}
CAP = ["nice", "-n", "19", "taskset", "-c", "0,1"]
FONT = f"{W}/Newsreader-Disp600.ttf"
FPS = 24
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"
# one warm, soft film grade for every shot, so reels of different decades match
GRADE = ("eq=contrast=1.06:saturation=0.82:gamma=0.97,"
         "colorbalance=rs=0.04:gs=0.01:bs=-0.04:rm=0.03:bm=-0.03,"
         "noise=alls=7:allf=t,vignette=PI/5")


def run(cmd, tries=4):
    # network reads from archive.org can fail for a moment (DNS, resets): retry
    for k in range(tries):
        r = subprocess.run(CAP + cmd, capture_output=True, text=True)
        if not r.returncode:
            return
        time.sleep(20 * (k + 1))
    sys.exit(f"FAILED: {' '.join(cmd)[:300]}\n{r.stderr[-2000:]}")


def shot(i, s, fmt, grade=GRADE, pre=""):
    w, h = FMT[fmt]
    out = f"{W}/work/{fmt}/s{i:02d}.mp4"
    if os.path.exists(out):
        return out
    z = s.get("zoom", 1.0)
    # picture area of the scan (film strips show sprockets and the next frames)
    x0, x1, y0, y1 = s.get("box", [0, 1, 0, 1])
    # subject centre, measured on the full frame, mapped into the box
    xc = (s.get("xc", 0.5) - x0) / (x1 - x0)
    xc = xc if fmt == "vertical" else 0.5 + (xc - 0.5) * 0.4
    yc = 0.5
    vf = (f"{pre}crop=iw*{x1-x0}:ih*{y1-y0}:iw*{x0}:ih*{y0},"
          f"scale=w='if(gt(a,{w}/{h}),-2,{w}*{z})':h='if(gt(a,{w}/{h}),{h}*{z},-2)':flags=lanczos,"
          f"crop={w}:{h}:'max(0,min(in_w-{w},in_w*{xc}-{w}/2))':'max(0,min(in_h-{h},in_h*{yc}-{h}/2))',"
          f"setsar=1,fps={FPS},{grade},format=yuv420p")
    src = f"https://archive.org/download/{s['id']}/{s['file']}"
    run(["ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-user_agent", UA,
         "-ss", str(s["t"]), "-i", src, "-t", str(s["d"]), "-an", "-vf", vf,
         "-c:v", "libx264", "-preset", "slow", "-crf", "15", out])
    return out


def build(edit, fmt):
    w, h = FMT[fmt]
    os.makedirs(f"{W}/work/{fmt}", exist_ok=True)
    os.makedirs(f"{W}/out", exist_ok=True)
    pre = edit.get("pre", "")  # e.g. "bwdif=0," for interlaced SD telecine
    parts = [shot(i, s, fmt, edit.get("grade", GRADE), pre) for i, s in enumerate(edit["shots"])]
    lst = f"{W}/work/{fmt}/list.txt"
    with open(lst, "w") as f:
        f.writelines(f"file '{p}'\n" for p in parts)
    cut = f"{W}/work/{fmt}/cut.mp4"
    run(["ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-f", "concat", "-safe", "0",
         "-i", lst, "-c", "copy", cut])

    dur, end = edit["dur"], edit["end"]
    fs = 82 if fmt == "landscape" else 92
    ty = "h*0.80" if fmt == "landscape" else "h*0.70"
    chain = []
    for t in edit["texts"]:
        a, b = t["a"], t["b"]
        al = f"if(lt(t,{a}+0.6),(t-{a})/0.6,if(gt(t,{b}-0.6),({b}-t)/0.6,1))"
        # "|" marks a line break, used only in 9:16 where long lines do not fit
        lines = t["s"].split("|") if fmt == "vertical" else [t["s"].replace("|", " ")]
        n = len(lines)
        for k, line in enumerate(lines):
            txt = line.strip().replace("'", "’").replace(":", "\\:")
            dy = (k - (n - 1) / 2) * fs * 1.2
            chain.append(f"drawtext=fontfile={FONT}:text='{txt}':fontsize={fs}:fontcolor=0xF4EEE4:"
                         f"x=(w-tw)/2:y={ty}+({dy})-th/2:shadowcolor=black@0.6:shadowx=0:shadowy=3:"
                         f"enable='between(t,{a},{b})':alpha='{al}'")
    # end card: picture fades to dark brown, logo then wordmark fade in
    lw = 300 if fmt == "landscape" else 380
    ww = 1000 if fmt == "landscape" else 940
    ly = "(H/2-h-40)" if fmt == "landscape" else "(H/2-h-60)"
    fc = (f"[0:v]format=rgba[b0];[3:v]format=rgba[gr];[b0][gr]overlay=0:0,{','.join(chain) or 'null'},"
          f"fade=t=out:st={end}:d=1.2:color=0x1E1814[v0];"
          f"[1:v]scale={lw}:-1,format=rgba,fade=t=in:st={end+0.5}:d=0.8:alpha=1[lg];"
          f"[2:v]scale={ww}:-1,format=rgba,fade=t=in:st={end+1.1}:d=0.8:alpha=1[wm];"
          f"[v0][lg]overlay=(W-w)/2:{ly}:enable='gte(t,{end})'[v1];"
          f"[v1][wm]overlay=(W-w)/2:H/2+20:enable='gte(t,{end})',trim=0:{dur},format=yuv420p[v]")
    # cut.mp4 is shorter than dur; pad its tail with the last frame for the end card
    base = ["ffmpeg", "-nostdin", "-loglevel", "error", "-y",
            "-i", cut, "-loop", "1", "-i", f"{W}/logo.png", "-loop", "1", "-i", f"{W}/wordmark.png", "-loop", "1", "-i", f"{W}/grad-{fmt}.png"]
    fc = fc.replace("[0:v]format=rgba", f"[0:v]tpad=stop_mode=clone:stop_duration={dur},format=rgba", 1)
    silent = f"{W}/out/yours-{fmt}-nomusic.mp4"
    run(base + ["-filter_complex", fc, "-map", "[v]", "-t", str(dur),
                "-c:v", "libx264", "-preset", "slow", "-crf", "18", "-maxrate", "14M", "-bufsize", "28M", "-r", str(FPS),
                "-movflags", "+faststart", silent])
    fo = edit.get("fade_out", 4)
    run(["ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-i", silent, "-i", f"{W}/{edit['music']}",
         "-filter_complex", f"[1:a]atrim=0:{dur},afade=t=out:st={dur-fo}:d={fo},loudnorm=I=-14:TP=-1.5[a]",
         "-map", "0:v", "-map", "[a]", "-c:v", "copy", "-c:a", "aac", "-b:a", "256k",
         "-movflags", "+faststart", "-t", str(dur), f"{W}/out/yours-{fmt}.mp4"])
    print("built", fmt, flush=True)


if __name__ == "__main__":
    edit = json.load(open(sys.argv[1]))
    which = sys.argv[2] if len(sys.argv) > 2 else "both"
    for fmt in (["landscape", "vertical"] if which == "both" else [which]):
        build(edit, fmt)
