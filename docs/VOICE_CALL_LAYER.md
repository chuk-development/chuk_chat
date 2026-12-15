# The voice call is a layer over the chat

Owner request 2026-12-14, Plane CHAT-300. Applies to normal chats and to
Agents threads (sidekicks).

## The model

- **The voice model talks.** It runs in the voice worker
  (`api_server/voice/`). It answers quick things with its own tools
  (weather, time, search) and speaks short.
- **The chat model works.** Real work goes through `delegate_task` →
  RPC `chuk.delegate` → `ChatVoiceDelegate` / `AgentsVoiceDelegate`
  (`lib/platform_specific/chat/voice/voice_task_delegates.dart`). The task
  lands in the chat as a user message with the 🎙 marker
  (`voiceTaskMessageText`), the chat model (or the Agents host) answers it in
  the chat, and the result goes back to the worker (`chuk.task_result`).
  The worker speaks a short version; the chat shows the full answer.
- **The call does not enter the chat history.** Spoken turns stay in the
  call panel while the call runs. Nothing is written per turn.

## When the call ends

`ChatVoiceBinding._onCallEnded` → `VoiceCallAftercare.handle`
(`lib/platform_specific/chat/voice/voice_call_aftercare.dart`), once per
call:

1. **One call row.** A user row with `voiceCall` = the
   `VoiceCallRecord` JSON (turns, cards, summary state) and
   `messageId` = `voicecall:<start µs>`. It draws as
   `VoiceCallRecordCard`, a compact pill. Tap it to read the scrollable
   transcript, cards, open requests and summary. Tap the header to collapse.
   `voiceCallHistoryText` puts the summary or a pending note in the row's
   `text`. The history builder reads only that field. The transcript stays
   out of subsequent chat requests.
2. **Summary.** Only when the user said something. It first waits (up to
   3 min) for the tasks the call handed over, so their results are in it.
   `VoiceCallSummaryService` uses the built-in DeepSeek chat model
   (`ChatProfileService.builtinModelId`, Flash 1214) with Auto provider
   selection. The hosted request carries purpose `voice_summary` and no
   chat id, so it leaves the chat stream free. DeepSeek returns JSON
   `{summary, open_tasks}`. Prose without JSON becomes a summary only.
3. **Takeover.** When `open_tasks` is not empty, one message
   (`voiceTakeoverMessageText`: 🎙 marker, summary, open requests) goes
   through the chat's own send path (the delegates' queue), after any turn
   still running. A spoken promise to do something after the call leaves
   the request open. Small talk, audio checks, cancelled requests and
   completed or running tasks need no new turn. The app also filters common
   test phrases and exact repeats of running or completed tasks locally.
   For an Agents thread the message includes the summary because the host
   cannot see the local call row.

Every write goes into the screen that shows the chat
(`upsertVoiceCallRow`, chat_screen_common_mixin.dart), else straight into
the encrypted chat store. Both use the normal payload (`voiceCall` field,
docs/CHAT_PAYLOAD_FORMAT.md).

## The chat is not on screen

The row and the summary are still written (into the store). The automatic
takeover only runs through a screen that shows the chat at that moment;
when there is none, the row keeps `takeover: pending` and the card shows
**Hand to chat**. The user sends it when they are back. Reason: a message
must not be sent into a chat nobody looks at, and only a screen has the
send path (model, tools, workspace).

## Limits

- DeepSeek receives the transcript for the summary, including for Agents
  calls. The call itself already ran through the hosted voice worker.
- Old `VoiceCallStore` records still migrate as single turn rows
  (`voice_transcript_migration.dart`); rows written before CHAT-300 stay
  as they are.
- Tests: `test/voice/voice_call_summary_test.dart`,
  `test/voice_integration/voice_call_aftercare_test.dart`.
