# SPEC: chuk-21-lab-report (privacy series, wave 2 "Who holds the key?", episode 21)

GOAL:    The lab results are in, the doctor is weeks away. The user sends a photo of the sheet
         and asks what TSH 4.9 means; Chuk Chat explains. Storage only holds the `.enc`
         ciphertext of that photo. "Who holds the key? You."
CLAIM:   PRIVACY_CLAIMS.md, Files and images (may say): your photos, scans and files are
         encrypted on your device before they are stored; Storage only holds `.enc`
         ciphertext. Not said: "the server never sees your files" (the model gets the photo
         to answer), "nobody can read it", "end-to-end".
CODE:    image_storage_service.dart (encryptBytes envelope {"v":"1","kv":1,"nonce",
         "ciphertext","mac"}, object images/<uid>/<uuid>.enc). The ciphertext on screen is the
         real encryptBytes of the exact JPEG the film attaches (`_work/make_assets.py`,
         random key, thrown away).
OUTPUT:  16:9 1920x1080 (this folder, X post) and 9:16 1080x1920
         (`../chuk-21-lab-report-vertical`, Reel), 30 fps, 45.0 s. Both from `_work/episode.py`.
TIME:    `s2-sky-falling-45s.wav`, 122.6 BPM. Cuts on beats (strength >= 0.4):
         4.18 7.12 13.98 21.36 24.75 31.41 38.24. The object opens on the drop (27.48).
LOOK:    08 (canvas + grid, tan, brown block once, ink, Newsreader 600, real dark app UI,
         cursor, typing 18 chars/s, push-ins <= 1.06).
SHOTS:
  s01  0.00- 4.18  canvas: a fictional lab sheet (Westbrook Example Laboratory, Jordan Sample,
                   SAMPLE stamp), blue pen loops "4.9 H" and "0.4 – 4.0", writes a "?".
                   Sticky note "Doctor / 6 January / 9:30". Generic, unbranded paper.
  s02  4.18- 7.12  card: "The results are in. / The appointment is weeks away."
  s03  7.12-13.98  photo IMG_3187.jpg dragged into the real composer (drop overlay, 72 px
                   attachment card), I-beam, "what does TSH 4.9 mean?", hand clicks send.
  s03b 13.98-21.36 photo above the coral bubble, "Worked for 3s", the answer streams.
  s04 21.36-24.75  card: "So who has all this now?"
  s05 24.75-31.41  Supabase Storage images/<uid masked>: five `.enc` objects; the newest is
                   opened: the encryptBytes envelope. "Your scan, as we store it."
  s06 31.41-38.24  brown block: "Who holds the key?" "You." + "Your photos, scans and files
                   are encrypted on your device before they are stored."
  s07 38.24-45.00  tan end card: logo.svg + wordmark.svg, chuk.chat.
BANNED:  invented UI, real names, labs or brands, real patient data, "nobody reads it",
         "end-to-end", "the server never sees your files", glow, coloured shadows, text-glyph icons.
