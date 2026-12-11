# SPEC: chuk-25-open-office (privacy series, wave 2, episode 25, "the jab")

GOAL:    The whole office pastes company numbers into generic chat windows. "Who holds the key?"
         Pause. The same numbers go into the real Chuk Chat; the stored row is ciphertext. "Me."
CLAIM:   PRIVACY_CLAIMS.md, Chats + Key (may say): encrypted on your device before we store them;
         our server stores only ciphertext; your key never leaves your device. Not said: "nobody
         can read it", "end-to-end", "not even we", anything about another product.
LEGAL:   The other chat window is fully generic (pieces.py): paper-white card, blank title pill,
         tan bubbles, input line, square send key in the series' soft brown, drawn arrow. No name,
         no logo, no colours or layout of any real product (UWG section 6). Company and numbers are
         fictional.
OUTPUT:  16:9 1920x1080 (this folder, X post) and 9:16 1080x1920 (`../chuk-25-open-office-vertical`,
         Reel), 30 fps, 45.0 s, both from `_work/episode.py`.
TIME:    `s2-sky-falling-45s.wav`, 122.6 BPM, beat 0.49 s. Cuts on beats:
         5.66 12.02 16.91 19.86 24.75 27.48 32.85 38.73. The quiet dip 18-19.8 is the pause after
         the question; 27.48 (the track opens up) cuts to the server.
LOOK:    08's no-people grammar: canvas + grid, desks as tan shapes, ink monitor bezels, Newsreader
         600, real dark app UI, cursor, typing 18 chars/s, brown block once, tan end card.
SHOTS:
  s01  0.00- 5.66  open office, 6 desks (2 rows in 16:9, 3 rows in 9:16), five windows type and
                   send one line each ("Q3 revenue 4.2M, layoffs planned", "Salary bands 2027, all
                   staff", ...); the desk with the "Intern" plate stays empty. "Monday morning.
                   Open office."
  s02  5.66-12.02  close-up, 3 windows (9:16: 2): two more messages each ("Add the names of the
                   12.", "Keep it secret for now."). "Every number goes in."
  s03 12.02-16.91  the whole office, every window full; push-in to the intern's empty window.
  s04 16.91-19.86  canvas: "Who holds the key?", then stillness (music dip).
  s05 19.86-24.75  real composer: "Q3 revenue 4.2M, layoffs planned. Draft the memo.", send.
  s06 24.75-27.48  coral bubble + the answer streams (memo draft).
  s07 27.48-32.85  encrypted_chats table, cursor opens the newest encrypted_payload: the real
                   sealChatPayload envelope {"v":"2",...}. "Our server stores only ciphertext."
  s08 32.85-38.73  brown block: lock, "Who holds the key?", "Me.", "Encrypted on your device. /
                   Your key never leaves it."
  s09 38.73-45.00  tan end card: logo.svg + wordmark.svg, chuk.chat.
BANNED:  real brands/logos/product UI, people, glow, coloured shadows, text-glyph icons, real data.
