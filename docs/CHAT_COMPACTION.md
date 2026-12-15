# Chat compaction (2026-11-05)

Long chats are summarized before they fill the model's window. The short
rules are in `docs/GOTCHAS.md` ("Chat compaction"); this is the full
reference.

Code: `lib/features/chat/services/chat_compaction.dart` (pure logic),
`lib/features/chat/services/chat_compaction_runner.dart` (catalogue, model choice, send),
test: `test/features/chat/services/chat_compaction_test.dart` + the "chat compaction"
group in `prompt_cache_stability_test.dart`.

- **When:** before the first pass of a normal send (desktop
  `desktop_send_logic.dart`, mobile `streaming_message_handler.dart`), after
  the turn's system prompt is built. Trigger `min(W*0.8, W-O-H)`, H = 65536
  but at most `(W-O)/2` so small windows still work; O = the model's
  completion cap, else W/4. Keep the newest `0.16*(W-O)` tokens verbatim
  (always at least the last user turn). The old hard "Too much context"
  stop in `message_composition_service.dart` is gone.
- **Estimate (14):** anchored on the last real usage (prompt + completion of
  the newest answer with a stored `usage`, not older than the latest
  compaction's `madeAt`) plus an estimate of what came after. Without one it
  is the full estimate. Images use the per-model formula
  (`lib/features/chat/services/image_token_estimator.dart`: DeepSeek patch grid, Anthropic
  w*h/750, OpenAI 512 tiles) from the data URL header; unknown = 1000.
- **The summary request is a continuation**: the same system prompt, the same
  `tools[]` (`tool_choice: none`), the history byte for byte up to the kept
  tail (`ChatHistoryBuilder.build(messageStarts:)` gives the cut), plus one
  user instruction (8 sections), `x_chuk.purpose = compact`. A summary that
  is not smaller than the span it replaces is rejected; a failed compaction
  sends the turn as it is.
- **Never the live list.** `beforeSend` / `compactNow` only read the rows
  they get and summarize a copy of `0..end-1` (the request takes seconds;
  a chat switch refills the screen's list with another chat). The send
  rebuilds its history from `CompactionOutcome.messages` and writes the
  record back with `writeInto`, which checks the row is the same message
  (`ChatCompaction.sameMessage`: `messageId`, else sender + text +
  `sentAt`). Desktop `_storeCompaction` writes to the screen's list only
  when it still shows the chat, else to the turn's background snapshot or
  the stored chat (`ChatCompactionRunner.applyToStored`); mobile hands the
  row to `onCompactionStored` (same check) and the turn's own snapshot
  carries it. Test: "a chat switch during the summary request leaves chat
  B alone".
- **Failures cost money, so they back off.** A failed automatic
  compaction is not tried again before the chat has
  `failureBackoffMessages` (4) more messages. When the request does not fit
  the window (estimate >= W) and nothing was compacted, the send stops with
  `ChatCompaction.overflowError` ("Too much context …") instead of going
  out blind. A span larger than the summarizing model's window loses its
  oldest turns first (`fitPrefix`, a prior checkpoint stays). One summary
  per chat at a time: a send while `/compact` runs (or the reverse) gets
  `busy` (`ChatCompactionRunner.isRunning`).
- **Tail size** (`messageTokens`) counts text, documents, the turn's
  replayed tool rounds (`modelContext` transcript) and its images.
- **Usage is per turn.** Every send calls `ChatTurnStats.beginTurn`, so an
  answer without usage never stores (and the estimate never anchors on)
  the reply before it.
- **Model switch (17, 97):** the model that answered last writes the
  summary (its prefix is cached); a newly selected model only after it
  answered once. It is kept when its window is known and the request fits
  it (window at least the new one, or above the estimate;
  `ChatCompaction.summarizeWithPrevious`). Threshold and tail come from the
  new model.
- **System rebuild (94):** a new record carries `sys: 1`. The summary is
  written under the old system prompt; the next request builds the system
  prompt once from the state reached at the first kept message
  (`docs/PROMPT_CACHE_SECTIONS.md`). Older records keep the first snapshot.
- **Storage:** `compactSummary` on the first kept user message (see
  `docs/CHAT_PAYLOAD_FORMAT.md`). From then on the history is
  `[checkpoint preamble + <compacted-summary>…]` + the tail, after the frozen
  system prompt; earlier messages still feed the prompt-state walk
  (snapshot, state diffs) but add no entry, and the transcript budget counts
  only the tail. The chat list draws `CompactionDivider` above that message.
- **Resend, regenerate and continue compact too.** Desktop
  `_submitEditedMessage` runs `beforeSend` with `end` = the edited
  message (and recomputes the answer budget after a compaction); a
  continue compacts its history rows (`end` = their length, the last row
  is the answer it continues, `madeAt` = `end - 1` so that answer's next
  usage counts) and the summary goes onto the chat's own row at
  `tailStart`. Mobile resend/regenerate pass the live
  list (user row before the placeholder), the continue goes through
  `StreamingMessageHandler.onCompactionStored`. The headless outbox turn
  (`headless_chat_turn.dart`) compacts like a send: its rows end with the
  queued user message, and the summary is written back onto the stored row
  it marked. Not compacted: Agents threads (the host has its own context
  ladder).
- **`/compact`** (composer `/` menu, `onCompact`):
  `lib/features/chat/controllers/manual_compaction.dart` builds the request
  a send of the chat would build (turn system prompt with an empty user
  message, `tools[]`, history of the whole chat) and calls
  `ChatCompactionRunner.compactNow`, which runs `beforeSend` with
  `force: true` and `end` = the chat length. It summarizes everything
  before the last user turn, whatever the size; with an unknown window it
  keeps `manualRetainTokens` (16000). One run per chat at a time.
