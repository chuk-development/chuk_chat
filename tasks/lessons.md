# Lessons

## Never classify model output by its TEXT — classify by PROTOCOL/structure

**Date:** 2026-06-08

**Mistake:** To stop Kimi's chain-of-thought + draft HTML leaking into the
answer body, I first stripped fenced ```code``` blocks and matched on the
streamed text. User rejected this hard: "du kannst nicht nach Text filtern, das
ein Modell gibt — immer einen anderen Text. Es ist unmöglich danach zu filtern."

**Why it's wrong:** A model emits arbitrary, ever-changing text. Any
text-pattern heuristic (fenced code, key phrases, language) is brittle and
breaks on the next prompt.

**Rule for myself:** Decide what is "answer" vs "reasoning" vs "tool" using the
PROTOCOL only:
- "Did this round emit tool calls?" (known at round end) -> if yes, its content
  is working text -> fold into reasoning, never the answer.
- "Has a tool-call token appeared in the stream?" (`hasToolCallStartMarker`,
  structural delimiters incl. Kimi `<|tool_calls_section_begin|>`) -> suppress
  content from the answer body live.
- Fold content VERBATIM — never edit/strip the model's text.

If the only fix I can think of requires reading what the words say, stop — the
boundary I want is almost always available structurally (channel, delimiter,
round outcome).

## 2026-09-24 Antwortformate
- "Schoenerer Output" heisst: statisch bessere Darstellung der Modell-Antwort (Typografie, Layout, Markup), NICHT interaktive Widgets. Bei vagen UI-Wuenschen erst klaeren, ob statisch oder interaktiv gemeint ist.

## 2026-09-27 Marketing-Videos: jedes Video braucht eine eigene Aufgabe
- Fehler: Fuenf Launch-Videos gebaut, die sich gegenseitig kopieren. Vier
  starten mit Tippen in eine Box, drei nutzen denselben Boss-Burnout-Prompt,
  und keins zeigt einfach, was die App kann. Der Hook von 01 (Nachricht senden,
  nichts passiert, Logo setzt sich zusammen) hat keine Aussage.
- Regel: Vor dem Bauen einer Serie eine Tabelle "Video -> eine Aufgabe ->
  eigener Hook -> eigene Prompts" schreiben und auf Ueberschneidung pruefen.
  Kein Prompt, kein Hook, kein Endcard-Gimmick doppelt.
- Regel: Ein Feature-Video zeigt Ergebnisse (Chart, Karte, Bild, PDF), nicht
  das Absenden. Tippen ist nur dann der Hook, wenn das Tippen die Geschichte ist.
- Regel: Lesbarkeit an Einzelframes in voller Aufloesung pruefen, nicht an
  verkleinerten Kontaktbogen-Kacheln (Schaetzungen waren um Faktor 4 zu klein).

## 2026-10-09 "Schau dir X ab" heisst ein Teil, nicht das ganze Design
- Fehler: Auf "hol dir Screenshots von Grok Bot, mach das Desktop-Design
  ungefaehr nach, mehr von der Platzierung" die ganze Agents-Desktopansicht
  (Sidebar, Header, Blasen, Composer) im Grok-Stil umgebaut. Gemeint war nur
  das rechte Detail-Panel. Alles wurde zurueckgerollt.
- Regel: Bei "nachmachen/abgucken" von einer fremden App erst das konkrete
  Teil benennen und bestaetigen lassen, bevor mehrere Flaechen umgebaut werden.
  Unsere UI bleibt der Standard; uebernommen wird nur das genannte Element.
- Regel: Ein grosser Umbau zuerst als ein Bild im echten Target zeigen und
  die Richtung absegnen lassen, nicht alle Flaechen parallel fertig bauen.

## 2026-10-26 Marketing-Video 07: erfundenes UI, Standard-Features
- Fehler: Fuer den Anthropic-Stil ein helles UI erfunden statt das echte
  dunkle App-UI nachzubauen, und Web-Suche/Charts/Modelle/Connectors beworben.
  Besitzer: "sieht nicht aus wie unsere UI", "jeder AI-Chat hat das".
- Regel: UI in Videos immer 1:1 nach `assets/screenshots/*.webp` und dem
  Website-Nachbau (`~/git/chuk.chat/layouts/partials/uc/`) nachbauen, mit
  Vergleichsbild echt vs. Nachbau. Stil (Farbe, Grund) gilt nur fuer die
  Flaeche um das UI, nie fuer das UI selbst.
- Regel: Chuk-Chat-Werbung verkauft Privatsphaere (Verschluesselung auf dem
  Geraet, Server sieht nur Chiffretext, Open Source, kein Training, Germany),
  keine Funktionen, die jeder AI-Chat hat.
- Regel: Nie "niemand kann es lesen" behaupten; das Modell bekommt den Prompt
  im Klartext. Wahr ist: "gespeichert wird nur Chiffretext".

## 2026-10-26 Logo/Wordmark in Videos
- Fehler: Endkarte von 08 setzte "Chuk Chat" neu in Newsreader (Serif).
  Besitzer: "Logo muss das richtige Logo mit der richtigen Schrift sein, darf
  sich niemals aendern."
- Regel: Marke immer nur als `assets/logo.svg` (Zeichen) + `assets/wordmark.svg`
  (eingefrorene Pfade, Liberation Mono Bold, Slogan darunter), nur umfaerben,
  nie neu setzen, nie andere Schrift, Slogan nicht als eigener Text.

## 2026-11-20: Goldens nicht mitcommittet, CI rot
- Fehler: Beim Sammel-Commit nur `lib/`, `test/` und einzelne Docs gestaged.
  Die neu erzeugten Goldens unter `docs/screenshots/` fehlten, CI war rot.
- Regel: Vor einem UI-Commit `git status --short docs/screenshots` pruefen und
  geaenderte Goldens mit stagen. Einen neuen oder geaenderten Test auch allein
  laufen lassen (`--plain-name`), denn CI teilt die Shards pro Testfall.

## 2026-11-20: stop the Android emulator when the work is done

The tablet AVD stayed up "for the next test" and the owner saw it running.
Rule: when no step needs the emulator any more, `scripts/emulator.sh stop`.
To show him the app, use `--window`; otherwise it runs headless.

## 2026-12-12 · Refactoring must preserve the UI

A request to improve widgets and reduce code does not authorize a redesign.
Keep the existing component types, styling, layout, copy and interactions.
Check the same screens against the original revision at matching sizes and
text scales before accepting a shared widget. Keep any redesign separate.

## 2026-12-12 · Personal web retrieval

Distinguish a user's own search on their device from forwarding other
people's requests. Check which path actually spends credits before proposing
a change. Keep direct access a visible device setting and respect site limits.

## 2026-12-12 · Chuk Chat films

Review source frames at delivery size before cutting. An HD export cannot
recover missing detail in SD archive footage. Follow one human story per
film, give it its own sound, and deliver playable cuts in the requested
resolution. A research document alone leaves production unfinished.

## Chuk Chat films · 2026-12-12

The owner rejected the dance and lifestyle montage. A viewer must be able to
explain why this person opened Chuk Chat before seeing the closing card.
Start from an actual private question, show a useful answer and give the
person the last word. Check the logo against the current brand in context.
Stacking a small centred symbol over a left-aligned two-line SVG offsets the name.

## 2026-12-12 · Verify the installation target

The checkout can be on a different computer from the laptop in use. A
hostname can also suggest the wrong device. Use the SSH destination the
owner supplies, verify its hostname and active graphical session, then
replace the app there. Keep the build machine's running copy untouched.

## 2026-12-12 · Test the first message of a new chat

The local UUID exists before the encrypted chat reaches the server. Test a
tool that writes a dependent row on the first turn, before autosave and
while a write is in flight. Check the fallback with both a tool error and
an inline page in the same reply.

## 2026-12-12 · Native web surfaces and Flutter dialogs

A Linux WebKit child can cover a Flutter route even when the widget tree
looks correct. Exercise a real modal across the pane boundary on a private
display. Click inside the overlap, check which control received the click,
then check that the original page kept its state. Measure painted frames
separately from animation callbacks, both before and after interaction.

## 2026-12-12 · Check transitions and collapsed panes

A screenshot after the animation misses temporary resets to the origin.
Sample the transition itself and record viewport dimensions inside WebKit.
Test scroll input after collapsing both sidebars. In a compact sources list,
reserve slots for distinct sites that have actually produced an icon.

For parallel Linux builds, check both the project disk and temporary storage.
Keep large Flutter test and build files in a private directory on the project
disk when the shared temporary volume runs low.

Use StateSurface for clickable tabs. Run the UI library check when adding
a surface and exercise both typed media requests and fallback site links.
When changing the tool handler interface, compile the Sidekick implementation
too. Its turn context comes from the paired host.

## Film references · 2026-12-13

Listen to the complete reference before cutting. Map the first voice, the
changes in musical dynamics, location sound and final silence to the picture.
Use the rhythm to tell an original Chuk Chat story with its own sound.

## 2026-12-13 · Check the next keystroke after a shortcut

A shortcut can reach Flutter while WebKit still owns GTK keyboard focus.
Type a word immediately after triggering the command on a private display.
Check the text in both the chat field and the page. Counting callbacks
alone misses typing that lands in the wrong field.

## 2026-12-13 · Browser context in the composer

Follow the selected element from the page into the draft. The short tag
and inspect symbol should match the page indicator. Keep the full selector
available for disambiguation and retain the original data for the model.
Keep history controls in the layout so the native page never covers them.

## International films · 2026-12-13

Owner correction. Use English for every market, including speech, typography
and subtitles. Read a reference for its editing and sound. Avoid scenes of
people, including faces and hands. Use ElevenLabs for the voice and align
the CC mark, Chuk Chat and Private. Secure. Always. on one vertical axis.

### Offer tables
Use the classic Markdown table with linked names and favicons. Keep fields
in separate columns at every width. Do not stack a product below its vendor
or provide a second price-first view.

### Agents answer delivery

The owner wants complete messages. A tool call or status update does not
confirm the draft. Wait for the run result and keep explicit, complete
messages separate from draft text.

### Voice call navigation
Check the app-level navigator as well as the chat widget when testing a
call. A correctly rendered dock can still be hidden by an automatic route.
Verify the running desktop bundle on the target machine.

### Call controls
Use the Plauder pill with live levels for in-chat calls. Keep the area behind
it clear. Leave transcripts and the summary inside the expanded history row.

### Call ownership and spacing
Treat a completed call as a user message, including after reload. Share the
user row margins with calls and attachment-only messages. Test consecutive rows.

### Match user colours
A colour named from an example is a reference to the current user's message
theme. Resolve both foreground and fill with the shared chat palette, including
the active Sidekick. Verify different accents instead of asserting a fixed hex.

## 2026-12-18 · CHAT-339 · Do not forward the wheel overlay by overlay

The folded-panes scroll bug came back three times, because each fix
forwarded one more overlay (margins, rail, composer). The Sidekick header
floats over the transcript and still swallowed every wheel notch across
the full width. The pointer rests there right after the right pane is
folded. `ScrollFallbackListener` now wraps the whole thread pane and the
chat pane. Any wheel or trackpad pan that no nested scrollable takes moves
the transcript. Do not add a new per-widget forwarder. Do not let a scroll
activity set `shouldIgnorePointer`: the wheel glide blocked all hover and
clicks while it ran, which reads as a frozen app. To check, scan a grid of
wheel points over the whole pane, not a few spots.

## CHAT-352 · Size feedback to the action

A brief sidebar action should leave the composer free. Check the actual
notification width and hit area in a wide window and on a phone. Keep
undo available from the keyboard after the visual confirmation has gone.

### Sidebar icon weight

Check a new row action beside the existing pin at its actual display size.
A thin tick can disappear even if it shares the other icons' nominal size.

### Notification alignment

Align both edges to the sidebar cards. Keep the open sidebar width even
with the rail folded so short messages and actions stay in the same place.

### CHAT-358 · Model picker consistency

Compare the picker and its open submenu together. Use the same selection
glyph as the sidebar and keep the text origin, size and weight constant
when the selection changes. Check the first and last options at the lower
window edge.

When the desktop dropdown must open down, check a chat with the composer
docked at the bottom. Make room under the button before showing the list.
An empty chat with a centred composer will not catch a direction flip.

### CHAT-367 · Reference edits

Separate pacing and sound from subject matter. Lead with a real Chuk Chat
use case and its visual identity. A trading reel can guide timing without
bringing market charts, metrics or a trading narrative into the campaign.

### CHAT-368 · Sell privacy

Start with a provocative test of what the viewer would share. Let a
Sidekick solve the problem in that story. Keep screens out of the film.
Write a new score around the edits and leave room for sound effects.

### CHAT-371 · Reference fidelity

When the owner asks for the original edit with product substitutions,
keep its shot order, length, camera moves, typography and audio cues.
Replace the subject inside each shot. Check aligned frames before delivery.

### CHAT-373 · Quality reference, original product direction

Use the reference to set the bar for craft and momentum. Build the actual
shots from Chuk's capabilities and distinctive assets. Before rendering,
remove any visuals that would still read as another product, including
market-like marks with renamed labels. Show real Sidekick poses.

### CHAT-376 · Cut against the recording

When a reference track is requested, identify the recording and measure
its downbeats before composing the shots. Use the actual audio during the
edit. Make the subject's action land on the beat and review in motion.

## 2026-12-24 · CHAT-438 · Test a scroll from its resting place, in small steps

The folded-sidebar scroll report came back a fifth time. Every earlier test
wheeled 53 px notches, often from the middle of the thread. The chat holds
on to the bottom while it is less than 8 px away. A small step stayed inside
that band, and the next frame jumped back, so the chat never moved. The
message rail is drawn only while both sidebars are folded (half-screen
window). It asks for that next frame, so an open sidebar hid the bug.

- Start scroll tests at the bottom, use steps of 2 to 53 px, and leave idle
  frames between the steps. Compare sidebars open and folded.
- "At the bottom" is an intent, not only a distance: one step up lets go.
- An invisible run on the real GPU: `sway` with `WLR_BACKENDS=headless` and
  its own `XDG_RUNTIME_DIR`, a profile build of an `integration_test` with
  the thread seeded, and a `zwlr_virtual_pointer_v1` client for the wheel.
- `for x in $VAR` and `$DEFINES` do not split in zsh. Build with `bash -c`,
  or all defines end up inside `SUPABASE_URL`.
- With Settings > Diagnostics logging on, each turn of the wheel writes one
  "Wheel" line (steps, pixels asked, pixels moved). No line means that the
  event never reached the chat.

## 2026-12-25 · Chat follow: who moves the list while an answer streams

The owner scrolled up during a stream and the chat pulled him down again.
Three causes, none of them the wheel itself:

- The list got shorter (typing dots gone, a thinking block folded) and
  clamped the reader at the new end. "Distance 0" counted as "back at the
  bottom", so the next token followed again. Now only the reader's own move
  down (or the jump button, a send, an open) clears `_leftBottom`.
- An Agents replay after a run remounts the chat screen
  (`agents_thread_view.dart`, `_screenGeneration`), and a new screen opened
  at the end. The old screen now leaves the reader's place in `deactivate()`
  (not `dispose()`: the new screen opens the chat before the old one is
  disposed), and the new one opens there (`ChatScrollMixin._ReadingPlace`).
- A card at the end of the thread (`transcriptFooter`, e.g. a skill
  proposal) forced a scroll to the bottom.

A long answer is followed only until its question reaches the top
(`followAnchorRow`, `_followTarget`). Follow jumps only go down.
Tests: `test/features/chat/controllers/chat_scroll_follow_test.dart`.
