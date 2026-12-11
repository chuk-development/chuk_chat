# SPEC: chuk-17-resignation (privacy series, wave 2 "Who holds the key?", episode 17)

GOAL:    The user is quitting and cannot write the letter. Chuk Chat writes it. The stored chat
         is only an envelope of ciphertext. "Who holds the key? You."
CLAIM:   PRIVACY_CLAIMS.md, Chats + Key (may say): encrypted on your device before we store
         it; your key never leaves your device. Not said: "nobody can read it",
         "end-to-end" (the API and the model get the prompt in plain text to answer).
CODE:    encryption_service.dart sealChatPayload (envelope {"v":"2","kv":1,"nonce",
         "ciphertext","mac"}), table encrypted_chats (docs/DATABASE.md). The ciphertext on
         screen is the real seal of this chat (`_work/make_assets.py`, random key, thrown away).
OUTPUT:  16:9 1920x1080 (this folder, X post) and 9:16 1080x1920
         (`../chuk-17-resignation-vertical`, Reel), 30 fps, 45.0 s. Both from `_work/episode.py`.
TIME:    `s2-sky-falling-45s.wav`, 122.6 BPM. Cuts on beats (strength >= 0.4):
         4.18 7.12 13.98 21.36 24.75 31.41 38.24. The envelope opens on the drop (27.48).
LOOK:    08 (canvas + grid, tan, brown block once, ink, Newsreader 600, real dark app UI,
         cursor, typing 18 chars/s, push-ins <= 1.06).
SHOTS:
  s01  0.00- 4.18  canvas: three crumpled paper drafts "Dear Mark,", lines struck out one by
                   one ("I quit.", "I'm so sorry, but / I can't stay", "I have decided to").
                   Generic, unbranded paper (`_work/pieces.py` draft()).
  s02  4.18- 7.12  card: "You're quitting. / The letter won't come."
  s03  7.12-13.98  real composer: I-beam click, the prompt is typed ("write a short, kind
                   resignation letter to Mark. last day: end of March"), hand clicks send.
                   9:16: the field wraps to two lines (maxLines null), the composer grows.
  s03b 13.98-21.36 the chat: coral bubble, "Worked for 3s", the letter streams.
  s04 21.36-24.75  card: "So who has all this now?"
  s05 24.75-31.41  encrypted_chats table (16:9) / row editor panel (9:16); the payload cell is
                   clicked and opens: the whole envelope. "Your letter, as we store it."
  s06 31.41-38.24  brown block: "Who holds the key?" "You." + "Encrypted on your device before
                   we store it. / Your key never leaves your device."
  s07 38.24-45.00  tan end card: logo.svg + wordmark.svg, chuk.chat.
BANNED:  invented UI, real names or brands, "nobody reads it", "end-to-end", glow, coloured
         shadows, text-glyph icons.
