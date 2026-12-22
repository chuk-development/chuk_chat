"""Fetch the film frames behind the dot screens. Stops on a wrong licence.

Every item is read from https://archive.org/metadata/<id> first. Only the
licence marketing/PLAN.md allows for Prelinger films gets through.
"""
import json
import subprocess as sp
import urllib.request
from pathlib import Path

work = Path(__file__).resolve().parents[3] / "_scratch/time/work/frames"
work.mkdir(parents=True, exist_ok=True)
agent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"
public_domain = "http://creativecommons.org/licenses/publicdomain/"
frames = {  # item -> name: second
    "Conquerb1943": {"clock0": 535.333, "clock1": 535.833, "clock2": 537.0, "clock3": 537.5},
    "Designfo1956": {"crowd": 327.5, "stage": 330},
    "HowaWatc1949": {"gear": 420, "balance": 480, "bench": 902},
    "Backofth1938": {"radio": 30, "riders": 60, "driver": 90},
    "BetterUs1950": {"readers": 542},
    "WhatMake1947": {"pocket": 242, "jewels": 902},
}
for item, wanted in frames.items():
    q = urllib.request.Request(f"https://archive.org/metadata/{item}/metadata", headers={"User-Agent": agent})
    meta = json.load(urllib.request.urlopen(q, timeout=40))["result"]
    if meta.get("licenseurl") != public_domain:
        raise SystemExit(f"{item}: licence is {meta.get('licenseurl')}")
    print(item, "|", meta["title"], "|", meta.get("date") or meta.get("year"), "|", meta.get("creator"), "|", meta.get("sponsor"), "|", meta["licenseurl"])
    for name, second in wanted.items():
        out = work / f"{name}.png"
        if not out.exists():
            url = f"https://archive.org/download/{item}/{item}.mp4"
            sp.run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-user_agent", agent, "-ss", str(second), "-i", url, "-frames:v", "1", str(out)], check=True, timeout=60)
