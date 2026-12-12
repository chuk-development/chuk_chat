# Chuk Chat privacy series (from 2026-10-26)

Owner decision: video 08 (`marketing/videos/chuk-08-what-we-see`) is the
approved look. Make many more in the same design, one feature per video,
always with a privacy point, and publish them steadily for volume.

## Fixed for every episode

- **Look:** exactly 08. Anthropic no-people grammar
  (`marketing/_review/anthropic-ref/ANALYSIS.md`): brown paper canvas
  `#F4EEE4` with grid `#E6DCCD`, tan `#DCCBB4`, brown colour block `#5C4033`,
  ink `#2A1F17`, Newsreader serif lines, one big UI piece per shot, cursor,
  real typing, push-ins, cuts on beats.
- **UI:** the real app UI rebuilt 1:1 (dark warm grey, coral bubble, mono
  text), from `assets/screenshots/*.webp` and `~/git/chuk.chat` partials.
  Every new UI piece gets a fidelity image (real crop vs render) in `_work/fidelity/`.
  If a screen has no real screenshot, rebuild it from the Flutter widget
  code in `lib/` (colours, radii, sizes from the theme), never invent.
- **End card:** `assets/logo.svg` + `assets/wordmark.svg` as-is (only
  recoloured), `chuk.chat` in Liberation Mono. Never re-type the brand.
- **Claims:** only from `marketing/_shared/PRIVACY_CLAIMS.md` ("may say").
- **Length:** 45 s. **Formats:** 16:9 1920x1080 for YouTube and 9:16
  1080x1920 for Shorts/Reels/TikTok (same story, re-laid out, not cropped).
- **Render:** `--quality high --gpu -w 4`. Never CPU encoding.
- **Output:** `marketing/out/<nn>-<slug>.mp4` and `marketing/out/<nn>-<slug>-vertical.mp4`.
- **Shared code:** `marketing/videos/_lib/` (built from 08's `_work/build.py`).
  An episode is one spec file plus its own scene bits.

## Episodes

| # | Slug | Music | Privacy point (from PRIVACY_CLAIMS.md) | Story beat |
|---|---|---|---|---|
| 09 | your-files | s1-summer-bells-45s | Photos, scans and files are encrypted on your device before they are stored. | Drag a photo of a lab report into the composer, ask "what does this say about my thyroid?". Answer. Cut: the storage bucket listing `images/<uid>/<uuid>.enc`, open one: ciphertext. "Stored as ciphertext. / Only you hold the key." (storage + key only; never that the server or the model does not see the file) |
| 10 | private-images | s2-sky-falling-45s | Generated images are made with zero data retention, kept in server memory at most 15 minutes, then stored encrypted. | Type "a watercolour of our dog Bruno on the beach", the real image block generates. Cut: the request flags `"zdr": true, "data_collection": "deny"` highlighted, then the media manager showing the image as `.enc`. "Zero retention. / Then encrypted." (retention + storage only; never that the server does not see the prompt or image) |
| 11 | local-search | s3-english-garden-45s | Searching your chats happens on your device. | Real sidebar search, type "landlord", results appear instantly. A small counter "Requests while you search" stays at 0: scoped to the sidebar search filter, which filters in memory (desktop) or in an isolate (phone) and sends no request. Not a claim about the whole app or the search_chats tool. "There is no server search." |
| 12 | memory | s4-every-beat-45s | Instructions and memory are encrypted on your device before they are stored. | Workspace "Tax helper" with custom instructions and a memory line ("I'm self-employed since 2024"). Cut: the stored row is ciphertext. "It remembers you. Encrypted." |
| 13 | connectors | s1-summer-bells-45s | Connector sign-in runs between your device and the service; tokens stay in your device's secure storage. (Notion, Linear, Todoist only, never GitHub.) | Connect Notion: browser sign-in, back in the app, "Connected". Cut: "Stored in your device keychain". "Your logins stay with you." |
| 14 | just-an-email | s2-sky-falling-45s | An email and a password. No phone number. No tracking SDK in the app. Delete your account any time. | Real sign-up form, only email + password, typed. "No phone number. No ads, no tracking SDK in the app." Then account deletion dialog. "Leave whenever you want." |

## Wave 2 (2026-12-11): REJECTED by the owner on 2026-12-12

Product demo films drive no engagement. Folders removed from the repo (git
history has them, commits db1bfca and fd68c9d). Do not rebuild. See
`marketing/PLAN.md` for what we make instead.

### The rejected spec (history)

Source: `marketing/PLAN.md`. Same fixed rules as above (look of 08, claims, 45 s,
both formats, `--quality high --gpu -w 4` under `flock _shared/.render.lock`). Language
English, short lines, one thought per line. 16:9 is the X post, 9:16 is the Reel.

**Hero film 15 `hold-the-key`** (s3-english-garden-45s). Serif card lines on canvas:
"You had questions you never typed." Then the real composer, four times: a question is
typed and deleted again before it is sent (health, money, marriage, company). "So you kept
them." "What are you waiting for now?" Then one question is typed and sent, the real answer
streams. Cut: the stored chat row, sealed (real `seal_chat` ciphertext). Brown block:
"Encrypted on your device. / The key never leaves it." Tan: "You hold the key." End card.

**Series 16-25 "Who holds the key?"** One pattern for every episode:
s01 canvas hook: the mess before, with generic, unbranded paper pieces (notes, crossed-out
drafts, bills). s02 card: the situation in one line. s03 the real app: prompt typed and sent,
the answer streams (it solves the mess). s04 card: "So who has all this now?" s05 server
view: the stored row, then the opened envelope, ciphertext only. s06 brown block:
"Who holds the key?" then "You." and the claim line. s07 end card.
The claim line is the episode's "may say" row. Never "nobody reads it", never "end-to-end".

| # | Slug | Music | Claim (may say) | The mess and the prompt |
|---|---|---|---|---|
| 16 | salary | s1-summer-bells-45s | Chats are encrypted on your device before we store them. Your key never leaves your device. | Notes with numbers, "ask for more?" crossed out. Prompt: help me prepare a raise talk, I earn 52k, market is 60k. |
| 17 | resignation | s2-sky-falling-45s | as 16 | Three crumpled drafts "Dear Mark,". Prompt: write a short, kind resignation letter, last day end of March. |
| 18 | debts | s4-every-beat-45s | as 16 | Bills and a red "overdue" stamp. Prompt: three debts (card 2,400, car 6,100, phone 380), make a payoff plan. |
| 19 | wedding-speech | s3-english-garden-45s | as 16 | Index cards, "too long" note. Prompt: best-man speech, 2 minutes, one funny story about the camping trip. |
| 20 | business-idea | s1-summer-bells-45s | Your instructions, file names, file text and memory are encrypted on your device before they are stored. | Napkin sketch, "don't tell anyone yet". Workspace "Side project" with instructions. Prompt: check this idea for a dog-walking app. |
| 21 | lab-report | s2-sky-falling-45s | Your photos, scans and files are encrypted on your device before they are stored. | Lab sheet, values circled. Photo attached, prompt: what does TSH 4.9 mean? Server view: storage list `.enc`. |
| 22 | tax | s4-every-beat-45s | Instructions and memory are encrypted on your device before they are stored. | Shoebox of receipts. Workspace "Tax" with memory line "self-employed since 2024". Prompt: which costs can I deduct? |
| 23 | landlord | s3-english-garden-45s | Searching your chats happens on your device. There is no server search. Plus the chats line of 16. | Letters from the landlord. Sidebar search "deposit" finds the old chat at once, then a reply is drafted. |
| 24 | letter | s1-summer-bells-45s | as 16 | An empty card, "Dad" written and crossed out. Prompt: help me write to my father, we have not talked in four years. |
| 25 | open-office | s2-sky-falling-45s | as 16 | The jab. An open office, everyone pastes company numbers into a generic, unbranded chat window (no name, no logo, no real product UI). The intern asks "Who holds the key?" Silence. He shows Chuk Chat. "Me." |
