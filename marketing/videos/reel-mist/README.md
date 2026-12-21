# Mist · Chuk Chat

A 28-second landscape product cut. The downloadable render and audio
remain local. No reference picture is used. Clear the track and reel
audio rights before publishing.

## Track and timing

Three fingerprints of the [reference reel](https://www.instagram.com/reel/DhGZ1-bKsMM/)
at 7, 15 and 24 seconds all returned [Mist by EsDeeKid and Rico Ace](https://www.shazam.com/track/827153215/mist).
The recording repeats every 2.462 seconds. Count it at 97.5 BPM or in
[double time at 195 BPM](https://tunebat.com/Info/Mist-EsDeeKid-Rico-Ace/2NLOyWzztMiW5FmNhD83K6).

The working grid starts at 6.539 seconds. One sixteenth lasts 2/13 s.
The late section joins the first at 18.842 s, skipping five full bars
without stretching audio. The join ends just before the shared attack.
The voice-separated opening comes from the earlier audio pass. The
instrumental returns to the source recording at 6.805 s. Taps, a drag
and the latch are synthesized specifically for the quiet opening.

| Frames at 30 fps | Action |
| --- | --- |
| 0–118 | Privacy dare, then one concrete question |
| 119–195 | The shackle closes and the camera pushes through the mark |
| 196–343 | Five provider cuts and the model selector |
| 344–491 | Voice input and a match cut to the same chat across two devices |
| 492–712 | Sidekick lineup, individual poses and illustrative results |
| 713–841 | Cheer, then the original CC mark and domain |

## Local render

Start with the staged assets of [Your move](../reel-features/README.md)
and the opening dialogue separation from [the earlier cut](../reel-sidekick/README.md).
The required local inputs are `_scratch/reel/reference.mp4` and
`_scratch/reel/clean.m4a`. Run from this directory with FFmpeg, Python
Playwright Chromium, NumPy and SciPy installed.

```sh
python3 prep.py
python3 music.py
python3 render.py
python3 check.py
```

The output is `renders/Chuk-Chat-Mist.mp4`. For stills, pass frame
numbers to the renderer. The timeline waits for each required frame
to decode. The timing check reports distance to the nearest treble
transient for selected cues, and the strongest picture changes, so
musical subdivisions and camera leads can be checked in context.

[Anton](https://github.com/google/fonts/tree/main/ofl/anton) and its
OFL license are staged together. Inter, JetBrains Mono, the avatars,
device artwork, original Blender render and model marks are shared with
the app and the earlier film. Agent names and example tasks are fictional.
