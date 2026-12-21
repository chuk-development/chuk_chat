# Sidekick · reference cut

[Reference](https://www.instagram.com/reel/DhGZ1-bKsMM/) · 1,207 frames at
30 fps. This version follows the landscape original. The search, job data,
analysis code and approval are a fictional demonstration. The video sends
no application. Its privacy statement refers to cloud storage.

| Frames | Chuk Chat sequence |
| --- | --- |
| 0–46 | The model menu opens over the private question. |
| 47–197 | Macro view of a pay range, moving pointers, camera pullback. |
| 198–338 | CC flash, model wheel and encryption before cloud storage. |
| 339–557 | Code, a surface plot of 256 roles and a matrix of match scores. |
| 558–778 | Model selection, CV comparison and the best skills match. |
| 779–989 | Compensation analysis, minimum pay and an offer above it. |
| 990–1125 | Review, approve and share two documents with the recruiter. |
| 1126–1206 | Chuk Chat lockup and domain. |

## Local review

Keep the reference, soundtrack, comparison and renders outside Git.
Check music and reference rights before publishing. The intro uses
source separation, so some original ambience can change. At 6.8 seconds
the mix returns to the source recording. Two clicks, scroll ticks and
a sweep replace the quiet opening under the model selector.

Use FFmpeg, Python with Playwright Chromium, NumPy, Torch and Demucs
4.0.1 with htdemucs weights. Stage the downloaded MP4 as
`_scratch/reel/reference.mp4`. From this directory run the following.

```sh
python3 audio.py
python3 intro.py
python3 render.py
python3 offline.py
./review.sh
```

The renderer captures the existing Chuk composer and picker HTML from
the sibling reel-models directory, stages the app fonts and original brand
vectors and seeks the HyperFrames timeline. For selected frames only use
`python3 render.py 16 195 436 525 765 1052 1143`. The standalone HTML
plays and seeks offline. The MP4 uses the prepared AAC mix. The side-by-side
review uses the original picture on the left and the Chuk mix throughout.
