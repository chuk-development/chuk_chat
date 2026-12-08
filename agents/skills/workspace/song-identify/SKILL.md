---
name: song-identify
description: Identify the song playing in a video or an audio file, the way Shazam does, and report title and artist. Use whenever the user asks "which song is this", "what song is playing", "identify the song/track/music", "Shazam this", or sends an Instagram reel, TikTok, YouTube or other video link or an audio/video file and wants the music named.
metadata:
  version: "2.2"
---

# Identify the song in a video or audio file

The user sent one or more links or files and wants the song named. Run ONE
command and answer. Do not write your own download or recognition code, do not
check first whether tools exist, do not pitch-shift or loop over windows: the
script does all of that and takes about 10 seconds per link.

## The one command

```
python3 skills/song-identify/scripts/song_id.py "URL_1" "URL_2" ...
```

Pass every link the user sent in one call (Instagram reels, TikTok, YouTube,
X, Facebook, SoundCloud, Vimeo, Reddit) or a local file path. Use
`run_command` with a timeout of 300 s. Optional: `SONG_AT=75` when the user
names a second, `SONG_LEN=20` for a longer sample.

Run it from the workspace root as written (no `cd` first), and answer as
soon as it prints. The script deletes its own temporary files: no cleanup
step, no `memory_add`, no second check. One command, then the answer.

## Read the result

Each input prints one status line and a JSON object:

- `OK`: title and artist, plus album, year and the links. Answer with
  "Title by Artist", then the links: `spotify_url` (the exact track) or
  else `spotify_search_url`, then `apple_music_url` and `shazam_url`.
  Nothing else to do.
- `TAGGED`: Instagram itself names the song of the reel. Answer with it.
- `NO_MATCH`: Shazam knows no music in it. If the JSON says
  `"instagram": "original_audio"`, the reel uses its own sound (voice, its own
  music), not a catalogued song: say exactly that. Do not guess a title from the
  caption or the account name.
- `RATE_LIMITED`: Shazam refused the lookup (too many requests from this
  network). Say so in one sentence; if the JSON says `original_audio`, add that
  Instagram lists it as original audio. Do not retry in a loop. One retry is
  fine, not earlier than one minute later, and only for the inputs that were
  refused.
- `DOWNLOAD_FAILED`: the reason is in the JSON (private, deleted, region lock).
  Pass it on.
- `BAD_INPUT`: not a file and not a supported video link. Ask for the link.
- `SETUP_FAILED`: the JSON names what is missing; fix it as the
  installing-software skill says, then run the same command again.

## When the user wants more

Only after a `NO_MATCH` and only when the user asks: one more run with
`SONG_AT=<second>` where they hear the music, or `SONG_LEN=25`. Shazam
recognises recordings: a cover, a live take or a sped-up edit may not be in
its catalogue (a slowed or sped-up version often is, under that name).

## Why the script and not hand-written code

On 2026-12-05 the agent spent 15 minutes on four reels: it wrote a new
pipeline per reel, re-checked its tools every run, and the Shazam client
retried each refused request up to 20 times, which looked like "20 s per
window, no match". The script sends each lookup once, waits 5 s and 15 s
after a refusal, then reports `RATE_LIMITED` instead of a false `NO_MATCH`.
