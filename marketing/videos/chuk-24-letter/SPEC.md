# SPEC: chuk-24-letter (privacy series, wave 2 "Who holds the key?", episode 24)

GOAL:    Four years without a word to Dad. The card stays empty. Chuk Chat helps write the first
         lines. The stored chat is only an envelope of ciphertext. "Who holds the key? You."
CLAIM:   PRIVACY_CLAIMS.md, Chats + Key (may say): encrypted on your device before we store
         it; your key never leaves your device. Not said: "nobody can read it",
         "end-to-end" (the API and the model get the prompt in plain text to answer).
CODE:    encryption_service.dart sealChatPayload (envelope {"v":"2","kv":1,"nonce",
         "ciphertext","mac"}), table encrypted_chats (docs/DATABASE.md). The ciphertext on
         screen is the real seal of this chat (`_work/make_assets.py`, random key, thrown away).
OUTPUT:  16:9 1920x1080 (this folder, X post) and 9:16 1080x1920
         (`../chuk-24-letter-vertical`, Reel), 30 fps, 45.0 s. Both from `_work/episode.py`.
TIME:    `s1-summer-bells-45s.wav`, 109 BPM. Cuts on beats (strength >= 0.4):
         4.14 7.18 13.23 20.38 22.61 28.11 34.72 (the beat grid ends at 34.72, as in 16).
LOOK:    08 (canvas + grid, tan, brown block once, ink, Newsreader 600, real dark app UI,
         cursor, typing 18 chars/s, push-ins <= 1.06).
SHOTS:
  s01  0.00- 4.14  canvas: an open, empty greeting card (16:9 side by side, 9:16 top/bottom),
                   blank envelope behind. "Dad," is crossed out; "Dear Dad," is written and
                   crossed out too. Generic, unbranded paper (`_work/pieces.py`).
  s02  4.14- 7.18  card: "Four years without a word. / Where do you even start?"
  s03  7.18-13.23  real composer: I-beam click, the prompt is typed ("help me write to my
                   father. we haven't talked in four years."), hand clicks send.
  s03b 13.23-20.38 the chat: coral bubble, "Worked for 3s", the short letter streams
                   (done at ~4.3 s, about 3 s left to read it).
  s04 20.38-22.61  card: "So who has all this now?"
  s05 22.61-28.11  encrypted_chats table (16:9) / row editor panel (9:16); the payload cell is
                   clicked and opens: the whole envelope. "Your letter to Dad, as we store it."
  s06 28.11-34.72  brown block: "Who holds the key?" "You." + "Encrypted on your device before
                   we store it. / Your key never leaves your device."
  s07 34.72-45.00  tan end card: logo.svg + wordmark.svg, chuk.chat.
BANNED:  invented UI, real names or brands, "nobody reads it", "end-to-end", glow, coloured
         shadows, text-glyph icons.
