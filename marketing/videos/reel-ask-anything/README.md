# Ask me anything (storyboard, not yet a film)

"The X" (`../reel-time/`) was rejected on 2026-12-23: it was about other apps
and free time. A viewer did not learn what Chuk Chat is. The rule from that:
**every shot shows Chuk Chat or something Chuk Chat does.** Test it with the
sound off and the last shot covered.

## Idea

"Ask me anything" is the real text in our input field. People do not ask an AI
everything, because the question is private. The film types the questions
nobody says aloud into the real app, then shows why you can ask them here.

## Order

| Shot | Picture | Product fact |
| --- | --- | --- |
| 1 | Ask me anything | the real input field |
| 2 | Can my boss read this? | the hook |
| 3 | This is what we store. | encrypted on the device, the server stores ciphertext |
| 4-6 | Three private questions, three real themes | what people use it for |
| 7 | Only open models. | open-weight models, pick one per chat |
| 8 | Sidekicks | agents that finish a task |
| 9 | An invoice email | a finished result, not only text |
| 10 | Same chat, computer and phone | sync |
| 11 | €20 a month. No ads. No tracking. | the plan |
| 12 | CC, Chuk Chat, Private. Secure. Always. | |

The text line of shots 1 to 6 stays on the same pixels.

Shot 3 shows storage only. Do not answer the hook with "No" or "Nobody can":
`../../_shared/PRIVACY_CLAIMS.md`. It says "only open models", not "any".

## Files

- `board.dart` draws the app pictures with the harness of `../reel-time/app.dart`.
  `./ft.sh board.dart`, or `ONLY=chats ./ft.sh board.dart` for shots 9 and 10.
- `board.html` and `board.py` make the stills in `_scratch/ask/ansehen`.
- The Sidekicks are frames of the app's own avatar, from `../reel-features/media`.
