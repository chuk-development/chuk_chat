# Chuk Chat model reel

[LuxAlgo reference](https://www.instagram.com/reel/DhGZ1-bKsMM/) · desktop · 30 fps.
The local review copy uses the supplied reel's audio. The public source tree
excludes the reference, the mix and both exports. Clear the audio rights
before publishing or replace the mix.

From this directory, with FFmpeg, Python Playwright and its Chromium installed,
prepare the AAC mix from a local reference copy and render.

```sh
ffmpeg -i /path/to/reference.mp4 -map 0:a:0 -c:a copy mix.m4a
python3 render.py
python3 offline.py
```

Open `renders/Chuk-Chat.mp4` or the standalone `renders/Chuk-Chat.html`.
The HTML file includes the motion code and an MP3 fallback for browsers
without AAC. Click the canvas to play or pause. The player below it seeks.
Run `python3 render.py 36 149 422 938` to capture just those frame numbers.

## Editing

- `home.html` and `chat.html` reconstruct the dark desktop composer and
  reply at 1440 × 810. The palette follows `lib/shared/theme/constants.dart`.
- `picker.html` follows ChatModeSelector's 328 px popup width and 418 px
  height cap. The pinned models and replies are examples.
- `render.py` captures the DOM layouts at double resolution and stages
  repository fonts, brand vectors and GSAP under `capture/`.
- `film.js` drives the HyperFrames timeline in seconds. The CC tunnel
  uses the actual app logo. The provider orbit uses the model catalogue's
  vector assets. No live account or API is connected.
