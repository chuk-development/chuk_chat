# SPEC: chuk-18-debts (privacy series, wave 2 "Who holds the key?", episode 18)

GOAL:    Three bills, one overdue. The real app makes a payoff plan. Then: who has all this
         now? The stored chat row is ciphertext. "Who holds the key?" "You."
CLAIM:   PRIVACY_CLAIMS.md, Chats + Key (may say): chats are encrypted on your device before
         we store them; your key never leaves your device. Not said: "nobody reads it",
         "end-to-end" (the server and the model get the chat in plain text to answer).
CODE:    encryption_service.dart sealChatPayload (envelope {"v":"2",...}); table
         encrypted_chats (docs/DATABASE.md). Ciphertext: `_work/make_assets.py` seals the
         exact prompt + answer of `_work/story.py` with chukvid.cipher.seal_chat (random key,
         thrown away) -> `_work/cipher.json`.
OUTPUT:  16:9 1920x1080 (this folder, X post) and 9:16 1080x1920 (`../chuk-18-debts-vertical`,
         Reel), 30 fps, 45.0 s. Both from `_work/episode.py` + `marketing/videos/_lib`.
TIME:    `s4-every-beat-45s.wav`, 123.4 BPM. Cuts on beats: 3.90 6.81 13.62 20.46 22.88
         28.73 35.06 (last beat; the track rings out under the end card).
LOOK:    08 (canvas + grid, tan, brown block once, ink, Newsreader 600, real dark app UI,
         cursor, typing 18 chars/s, push-ins).
SHOTS:
  s01   0.00- 3.90  canvas: three generic, unbranded bills (Card statement 2,400.00,
                    Car loan 6,100.00, Mobile plan 380.00), red "OVERDUE" stamp lands on the
                    phone bill's ruled lines (amounts stay readable). `_work/pieces.py`.
  s02   3.90- 6.81  card: "Three debts. No plan yet."
  s03   6.81-13.62  real composer (ui.composer): I-beam click, types "Debts: card 2,400,
                    car 6,100, phone 380. Make me a payoff plan.", hand clicks send.
                    9:16: the field wraps to two lines and the composer grows upwards.
  s03b 13.62-20.46  user bubble + answer streams word by word (4 short paragraphs, no tools).
  s04  20.46-22.88  card: "So who has all this now?"
  s05  22.88-28.73  Supabase table encrypted_chats (9:16: id + encrypted_payload only), the
                    row is clicked, the cell opens: the real v"2" envelope. "Your chat, as we
                    store it."
  s06  28.73-35.06  brown block: lock, "Who holds the key?", "You.", claim lines (tan).
  s07  35.06-45.00  tan end card (logo.svg + wordmark.svg, chuk.chat).
BANNED:  invented app UI, brand names/logos on the bills, real personal data, "nobody can
         read it", "end-to-end", "not even we", glow, coloured shadows, text-glyph icons.
