#!/usr/bin/env python3
"""Name the song in one or more videos / audio files. One call does it all.

    python3 song_id.py URL_OR_FILE [URL_OR_FILE ...]
    SONG_AT=75 SONG_LEN=20 python3 song_id.py URL     # a timestamp the user named

Per input it prints one line, then a JSON object:

    OK            {"title", "artist", "album", "released", "label", "shazam_url", ...}
    TAGGED        Instagram names the licensed song itself (no Shazam needed)
    NO_MATCH      Shazam knows no music in it (with "instagram": "original_audio"
                  when the reel uses its own sound, not a catalogued song)
    RATE_LIMITED  Shazam refused us twice; wait a minute, do not loop
    DOWNLOAD_FAILED / BAD_INPUT / SETUP_FAILED  with the reason

Why it is built this way (2026-12-05, Song agent, four reels, 15 minutes):
shazamio retries a refused request (HTTP 429) up to 20 times with backoff,
so a refusal looked like "20 s per window, no match", and the agent kept
sending more requests. A lookup that
is not refused takes about one second. A refusal waits 5 s, then 15 s,
then stops: a storm of retries is what keeps the refusal going.
"""

from __future__ import annotations

import asyncio
import html
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from urllib.parse import parse_qs, urlparse

SAMPLE_LEN = int(os.environ.get("SONG_LEN") or 12)
AT = os.environ.get("SONG_AT")
VENV = os.path.expanduser("~/.cache/song-identify/venv")
VPY = os.path.join(VENV, "bin", "python")
# yt-dlp's generic extractor would fetch ANY pasted URL: only these hosts.
HOSTS = (
    "youtube.com", "youtu.be", "music.youtube.com",
    "instagram.com", "tiktok.com", "vm.tiktok.com",
    "x.com", "twitter.com", "facebook.com", "fb.watch",
    "soundcloud.com", "vimeo.com", "reddit.com", "v.redd.it",
)
# Instagram serves the full reel page (with its music tag) to a search
# crawler; a browser UA gets the login wall.
CRAWLER_UA = "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)"

RECOGNIZER = r'''
import asyncio, json, sys
from aiohttp_retry import ExponentialRetry
from shazamio import Shazam
from shazamio.client import HTTPClient

WAITS = (5, 15)  # after a refusal; then give up with RATE_LIMITED

async def one(shazam, wav):
    for attempt in range(len(WAITS) + 1):
        try:
            data = await asyncio.wait_for(shazam.recognize(wav), 20)
            return {"ok": True, "track": data.get("track")}
        except Exception as exc:  # shazamio raises RateLimited on HTTP 429
            limited = "RateLimited" in type(exc).__name__ or "429" in str(exc)
            if limited and attempt < len(WAITS):
                await asyncio.sleep(WAITS[attempt])
                continue
            return {"ok": False, "limited": limited, "error": f"{type(exc).__name__}: {exc}"[:300]}

async def main():
    shazam = Shazam(http_client=HTTPClient(retry_options=ExponentialRetry(attempts=1)))
    out = []
    for i, wav in enumerate(sys.argv[1:]):
        if i:
            await asyncio.sleep(1.2)  # a burst is what gets us refused
        r = await one(shazam, wav)
        out.append(r)
        if r.get("track") or r.get("limited"):
            break
    try:
        await shazam.http_client.close()
    except Exception:
        pass
    print(json.dumps(out))

asyncio.run(main())
'''


def sh(args: list[str], **kw) -> subprocess.CompletedProcess:
    return subprocess.run(args, capture_output=True, text=True, **kw)


def emit(status: str, payload: dict) -> None:
    print(status)
    print(json.dumps(payload, ensure_ascii=False, indent=1))
    sys.stdout.flush()


def setup() -> str | None:
    """The recogniser venv, built once and reused. None when it is ready."""
    for tool in ("ffmpeg", "ffprobe"):
        if not shutil.which(tool):
            return f"{tool} missing: follow the installing-software skill"
    if not os.path.exists(VPY):
        os.makedirs(os.path.dirname(VENV), exist_ok=True)
        if sh([sys.executable, "-m", "venv", VENV]).returncode != 0:
            return "python venv module missing: follow the installing-software skill"
    if sh([VPY, "-c", "import shazamio, aiohttp_retry"]).returncode != 0:
        r = sh([VPY, "-m", "pip", "install", "--quiet", "shazamio"])
        if sh([VPY, "-c", "import shazamio, aiohttp_retry"]).returncode != 0:
            return "pip install shazamio failed: " + (r.stderr or r.stdout)[-600:]
    return None


def classify(value: str) -> tuple[str, str]:
    """('file', path) or ('url', url); raises ValueError for anything else."""
    path = os.path.abspath(os.path.expanduser(value))
    if os.path.isfile(path):
        return "file", path
    if re.fullmatch(r"[A-Za-z0-9_-]{11}", value):
        return "url", f"https://www.youtube.com/watch?v={value}"
    u = urlparse(value if "://" in value else "https://" + value)
    host = (u.hostname or "").lower().removeprefix("www.").removeprefix("m.")
    if u.scheme in ("http", "https") and any(host == h or host.endswith("." + h) for h in HOSTS):
        if host in ("youtube.com", "music.youtube.com"):
            vid = parse_qs(u.query).get("v", [None])[0]
            if vid:
                return "url", f"https://www.youtube.com/watch?v={vid}"
        return "url", value if "://" in value else "https://" + value
    raise ValueError(f"not a file or a supported video link: {value!r}")


def instagram_music(url: str, workdir: str) -> dict | None:
    """Instagram's own tag on a reel: the licensed song, or 'original audio'.
    Read from the public page; no login. None when the page says nothing."""
    page = os.path.join(workdir, "page.html")
    r = sh(["curl", "-sL", "--max-time", "12", "-A", CRAWLER_UA, url, "-o", page])
    if r.returncode != 0 or not os.path.exists(page):
        return None
    text = open(page, encoding="utf-8", errors="replace").read()
    text = html.unescape(text).replace("\\/", "/")
    m = re.search(r'"music_info"\s*:\s*(null|\{)', text)
    if not m:
        return None
    if m.group(1) == "null":
        if '"original_sound_info"' in text:
            return {"instagram": "original_audio"}
        return None
    seg = text[m.start(): m.start() + 4000]
    title = re.search(r'"(?:song_name|title)"\s*:\s*"([^"]+)"', seg)
    artist = re.search(r'"(?:artist_name|display_artist)"\s*:\s*"([^"]+)"', seg)
    if title:
        return {"title": title.group(1), "artist": artist.group(1) if artist else None,
                "source": "instagram music tag"}
    return None


def download(url: str, workdir: str) -> tuple[str | None, str]:
    ytdlp = shutil.which("yt-dlp") or os.path.expanduser("~/.local/bin/yt-dlp")
    if not os.access(ytdlp, os.X_OK):
        return None, "yt-dlp missing: uv tool install yt-dlp"
    r = sh([
        ytdlp, "--no-playlist", "--no-warnings", "--no-embed-metadata",
        "-f", "ba[format_note*=original][protocol^=https]/ba[protocol^=https]/ba/worst",
        "-S", "+size,+abr", "-o", os.path.join(workdir, "audio.%(ext)s"), url,
    ], timeout=120)
    got = [os.path.join(workdir, f) for f in os.listdir(workdir) if f.startswith("audio.")]
    if not got:
        return None, (r.stderr or r.stdout)[-800:]
    return max(got, key=os.path.getsize), ""


def windows(duration: float) -> list[float]:
    if AT is not None:
        return [float(AT)]
    if duration <= SAMPLE_LEN + 2:
        return [0.0]
    # Not second 0 (silence, logo, talk). Three spread windows cover a song
    # that starts late or only plays under the outro.
    out: list[float] = []
    for f in (0.25, 0.55, 0.85):
        s = round(min(duration * f, max(0.0, duration - SAMPLE_LEN - 0.5)), 1)
        if s not in out:
            out.append(s)
    return out


def recognise(media: str, workdir: str) -> dict:
    p = sh(["ffprobe", "-v", "error", "-show_entries", "format=duration",
            "-of", "default=nw=1:nk=1", media])
    try:
        duration = float(p.stdout.strip())
    except ValueError:
        duration = 0.0
    starts = windows(duration)
    wavs = []
    for s in starts:
        wav = os.path.join(workdir, f"w{int(s * 10)}.wav")
        c = sh(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-ss", str(s),
                "-t", str(SAMPLE_LEN), "-i", media, "-vn", "-ac", "1", "-ar", "44100",
                "-c:a", "pcm_s16le", wav])
        if c.returncode == 0 and os.path.exists(wav):
            wavs.append((s, wav))
    if not wavs:
        return {"status": "DOWNLOAD_FAILED", "reason": "ffmpeg could not read the audio"}
    script = os.path.join(workdir, "recognize.py")
    with open(script, "w") as fh:
        fh.write(RECOGNIZER)
    r = sh([VPY, script, *[w for _, w in wavs]], timeout=90)
    try:
        results = json.loads(r.stdout.strip().splitlines()[-1])
    except (ValueError, IndexError):
        return {"status": "SETUP_FAILED", "reason": (r.stderr or r.stdout)[-600:]}
    for (start, _), res in zip(wavs, results):
        track = res.get("track")
        if track:
            meta = {}
            for sec in track.get("sections", []) or []:
                for m in sec.get("metadata", []) or []:
                    meta[m.get("title")] = m.get("text")
            return {"status": "OK", "title": track.get("title"), "artist": track.get("subtitle"),
                    "album": meta.get("Album"), "released": meta.get("Released"),
                    "label": meta.get("Label"), "genre": (track.get("genres") or {}).get("primary"),
                    "shazam_url": track.get("url"),
                    "window": f"{start:.0f}-{start + SAMPLE_LEN:.0f}s of {duration:.0f}s"}
        if res.get("limited"):
            return {"status": "RATE_LIMITED", "reason": res.get("error")}
    return {"status": "NO_MATCH", "windows": [s for s, _ in wavs], "duration": round(duration)}


def handle(value: str) -> None:
    t0 = time.time()
    try:
        kind, target = classify(value)
    except ValueError as exc:
        emit("BAD_INPUT", {"input": value, "reason": str(exc)})
        return
    workdir = tempfile.mkdtemp(prefix="song-id-")
    try:
        tag = None
        if kind == "url" and "instagram.com" in target:
            tag = instagram_music(target, workdir)
            if tag and tag.get("title"):
                emit("TAGGED", {"input": value, **tag, "seconds": round(time.time() - t0, 1)})
                return
        if kind == "file":
            media = target
        else:
            media, why = download(target, workdir)
            if media is None:
                emit("DOWNLOAD_FAILED", {"input": value, "reason": why})
                return
        res = recognise(media, workdir)
        status = res.pop("status")
        if tag:
            res.update(tag)
        emit(status, {"input": value, **res, "seconds": round(time.time() - t0, 1)})
    finally:
        shutil.rmtree(workdir, ignore_errors=True)


def main(argv: list[str]) -> int:
    if not argv:
        print("usage: song_id.py URL_OR_FILE [URL_OR_FILE ...]")
        return 2
    problem = setup()
    if problem:
        emit("SETUP_FAILED", {"reason": problem})
        return 0
    for i, value in enumerate(argv):
        if i:
            time.sleep(1.5)
        handle(value)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
