# Ask me anything

A 19.7 s launch edit, 591 frames at 30 fps, in 1920x1080 and 1080x1920, on
eight bars of "Mist". Both files are composed on their own.

"The X" (`../reel-time/`) was rejected on 2026-12-23: a viewer did not learn
what Chuk Chat is. The rule from that: **every shot shows Chuk Chat or
something Chuk Chat does.** The owner approved this storyboard the same day.

## Idea

"Ask me anything" is the real text in our input field. People do not ask an AI
everything, because the question is private. The film types the questions
nobody says aloud into the real app, then shows why you can ask them here.

## The cut

| Frames | Picture | Product fact |
| --- | --- | --- |
| 0-13 | Ask me anything | the real input field |
| 14-75 | Can my boss read this? Typed, then silence. | the hook |
| 76-82 | The sentence turns into ciphertext, in place. | encrypted on the device |
| 83-128 | One line becomes the wall. This is what we store. (92) | the server stores ciphertext |
| 129-221 | Three questions. Typed in one look, held in the next (143, 176, 203). | six of the app's own themes, both layouts |
| 222-248 | Six models on one spot | open-weight models |
| 249-294 | Only open models. | the same six around CC |
| 295-368 | Finds it. Builds it. Sends it. Together from 337. | Sidekicks |
| 369-424 | Send Mrs Weber her invoice. The card (397), Send (416). | a finished result |
| 425-470 | One answer arrives on the computer, from 443 also on the phone. | sync |
| 471-516 | €20 a month. No ads. No tracking. | the plan |
| 517-590 | CC, Chuk Chat, Private. Secure. Always. Still from 531. | |

Every cut is within one frame of an attack of the track. All typed sentences
share left edge and baseline.

Shot 2 shows storage only. Do not answer the hook with "No" or "Nobody can":
`../../_shared/PRIVACY_CLAIMS.md`. Say "only open models", not "any". "Send"
opens the draft in the user's mail app, so do not add "Sent".

## Files

- `plates.dart` draws the app pictures with the harness of `../reel-time/app.dart`.
  `sidekicks.dart` runs the app's avatar painter.
- `film.html` is the whole picture side: `draw(f)` puts frame f on the page.
- `render.py` takes the frames. Fast moves get a 180 degree shutter.
- `sound.py` cuts the music and adds the keys. `verify.py` measures the films.
- `board.dart`, `board.html`, `board.py` are the storyboard.

## Build

```sh
FORMAT=wide ./ft.sh plates.dart; FORMAT=tall ./ft.sh plates.dart; ./ft.sh sidekicks.dart
python3 render.py wide 83 416      # stills, _scratch/ask/work/s_wide
./build.sh                         # both films, _scratch/ask/ansehen
python3 verify.py
```

## Traps

- `flutter test` waits for `.dart_tool/hooks_runner/shared/cnativeapi/.lock`.
  When another session builds in this checkout it gives up after 5 minutes. A
  copy of the repository, the SDK and the packages at the same absolute paths
  in the `video` container (`ssh video`) runs beside it. Never copy `.env`.
- The render container needs Chrome: `CHANNEL=chrome python render.py ...`.
- Few samples make fast text look like a comb. See `MOVES` in `render.py`.
