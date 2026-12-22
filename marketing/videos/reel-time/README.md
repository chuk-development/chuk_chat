# The X (Chuk Chat)

A 19.7 s launch edit, 591 frames at 30 fps, in 1920x1080 and 1080x1920.
Both files are composed on their own. Neither is a crop of the other.

One close button stands on the centre pixel for most of the film. Behind it
flips every screen that does not want you to leave. Then the real app helps
with one thing, and the same X, now the real one, closes it.

## The cut

| Frames | Picture | On the sound |
| --- | --- | --- |
| 0-75 | Please / close / this app. Still from 22. | 0, 11, 22 |
| 76-82 | The X alone, then cells. | 76, pickup at 79 |
| 83-147 | Twelve time thieves, 2 to 14 frames each. | first full hit at 83 |
| 148-180 | They want your time. The clock is later with each word. | 148, 157, 163, 172 |
| 181-193 | AI wants your job. | 181, 185, 189 |
| 194-221 | We want neither. 28 still frames. | 194 |
| 222-294 | One sentence typed through 13 real app looks. | full stop on 268 |
| 295-375 | Sent and answered. Complete from 336. | 295, 305 |
| 376-424 | Dinner, Dad, the gym. Three asks, three looks. | 376, 397, 411 |
| 425-442 | The whole window. | 425 |
| 443-452 | The real close button, 9x. Pressed on 451. | 443 |
| 453-516 | Gone. Your job is yours. So is your evening. | 453, 457, 485 |
| 517-590 | CC, wordmark, line. Locked from 531. | 517, 527, 531 |

"We want neither." and the typed sentence share left edge and baseline. The
four answers share left edge, baseline and size. Pictures: [SOURCES.md](SOURCES.md).

## Files

- `app.dart` mounts the app's own root widget headless, with an invented
  account and a scripted model behind `WebSocketChatService.debugHostedSend`.
  Typing, sending, streaming and layout are the shipping code.
- `app_plates.dart` draws the app at output size. The camera crops the live
  layer tree, so close-ups are drawn and not enlarged.
- `header.py` draws the GTK header bar that `linux/runner/my_application.cc`
  puts on the window on GNOME. Same widget, same calls.
- `plates.html` is the hostile side, `own.html` our type.
- `fetch.py` gets the archive frames and checks each licence. `halftone.py`
  turns them into dot screens.
- `brand.py` takes the first line of `assets/wordmark.svg` only.
- `film.py` holds the edit list. `sound.py` cuts the music. `beats.py`
  measures the grid of the source recording into `beats.json`.
- `verify.py` measures the finished films: cuts, X position, holds, sync.

## Build

```sh
./build.sh plates      # everything, about 10 min
./build.sh             # only assemble, when the app pictures exist
python3 film.py wide 83 451   # single frames to _scratch/time/work/s_wide
```

Needs Flutter, Chromium for Playwright, OpenCV, FFmpeg, Inkscape, Xvfb, GTK 3
with PyGObject, and the local mix `../reel-mist/mix.m4a`.
Films go to `_scratch/time/ansehen`, contact sheets to `_scratch/time/review`.

## Traps

- Use `ft.sh`. Its two defines keep the app away from `.env`.
- A desktop window under about 850 px puts the icon rail over the text.
- "Writing for 1s" reads the wall clock. `holdTurnClock` moves the start of
  the row, or the label shows render time.
- `NetworkStatusService` finds no network in a test and shows a toast.
  `stayOnline` runs on every pump.
- Styles without a font family show as blocks in the test engine. See
  `appTheme`.
- In portrait, the window at 425 holds the phone layout at 360 px. On Linux
  that layout needs the `PLATFORM_MOBILE` build flag. A normal desktop build
  keeps the desktop layout at every width.
- The chat text is set to 22, a step of the app's own text size slider.
- The glyph of the X is `window-close-symbolic` from Adwaita. It is 8 px in
  the title bar, so 72 px at 9x. Change one and the match is gone.
- The lens turns around the centre pixel. The X is drawn after it.
- `assets/wordmark.svg` has a second line with another slogan.
