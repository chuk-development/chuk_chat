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

1. **One call row.** An assistant row with `voiceCall` = the
   `VoiceCallRecord` JSON (turns, cards, summary state) and
   `messageId` = `voicecall:<start µs>`. It draws as
   `VoiceCallRecordCard`: one line, the summary under it, the transcript
   on tap. The row's `text` is `voiceCallHistoryText`: the summary (or
   "[Voice call, 3 min. Summary pending.]"). The history builder reads
   only `text`, so the chat model sees the summary and never the
   transcript.
2. **Summary.** Only when the user said something. It first waits (up to
   3 min) for the tasks the call handed over, so their results are in it.
   Model: `TitleGenerationService.smallModel` (`openai/gpt-oss-20b`), the
   provider resolved from the model cache like a title request, hosted,
   no chat id, purpose `voice_summary`
   (`lib/services/voice_call_summary_service.dart`). The answer is JSON
   `{summary, open_tasks}`, read defensively by `parseVoiceCallSummary`:
   prose without JSON becomes a summary with no open tasks, so a broken
   answer never hands work over.
3. **Takeover.** When `open_tasks` is not empty, one message
   (`voiceTakeoverMessageText`: 🎙 marker, summary, open requests) goes
   through the chat's own send path (the delegates' queue), after any turn
   still running. No open tasks: nothing is sent. For an Agents thread
   the message goes to the host; the host never sees the local call row,
   so the summary rides in the message.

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

- An Agents call summary goes to the hosted small model, not the host.
  The call itself already ran through the hosted voice worker.
- Old `VoiceCallStore` records still migrate as single turn rows
  (`voice_transcript_migration.dart`); rows written before CHAT-300 stay
  as they are.
- Tests: `test/voice/voice_call_summary_test.dart`,
  `test/voice_integration/voice_call_aftercare_test.dart`.
