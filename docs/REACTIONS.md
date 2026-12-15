# Reactions (CHAT-288)

A reaction in a messenger thread (an agent's own thread, a Sidekick) has a
meaning. This document gives the research, the meaning we chose, the exact
text the model gets, and the frames.

## Research summary (2026-12-11)

| Product | What a reaction means | Does the model see it? | Does it start a run? |
|---|---|---|---|
| ChatGPT | 👍/👎 rates one answer. On Free, Plus and Pro the rated chat can go into training. | No. | No. |
| Claude.ai | 👍/👎 stores the chat up to 5 years, apart from the user id. | No. | No. |
| Gemini | 👍/👎, humans can read it, kept up to 3 years. | No. | No. |
| Meta AI (WhatsApp) | Long press, then "Good/Bad response". Used to improve the AI. | Not documented. | No. |
| Character.ai | Stars rate a reply. A swipe makes a new reply. | No official source. | Swipe only. |
| Telegram Bot API | A bot sets reactions with `setMessageReaction` (one per message, a new one replaces it). A bot gets `message_reaction` updates only when it asks for them. | Only if the bot code passes it on. | Only if the bot code does it. |
| Hermes Agent (Nous) | Gateway status: 👀 when work starts, then 👍 on success or 👎 on failure. Off by default. Incoming reactions go to a plugin hook, not to the prompt. | No. | No. |
| OpenClaw | `ackReaction` (default 👀) on a received message. Incoming reactions become a system event, for example `Telegram reaction added: 👍 by Alice on msg 42`. The model can react with its `message` tool (`action: react`). | Yes, as text. | It can wake the agent. |
| Slack bots | The usual pattern is `reactions.add` with `eyes` when work starts. | Only if the bot passes it on. | `reaction_added` can start a workflow. |
| Discord bots | `MESSAGE_REACTION_ADD` event. | Only if the bot passes it on. | Only if the bot code does it. |

Sources: help.openai.com/en/articles/5722486, privacy.claude.com/en/articles/10023580,
support.google.com/gemini/answer/13594961, faq.whatsapp.com/711493831174250,
core.telegram.org/bots/api, hermes-agent.nousresearch.com/docs/user-guide/messaging/telegram,
docs.openclaw.ai/tools/reactions.md, docs.slack.dev/reference/methods/reactions.add.

Result: the large chat products use 👍/👎 as feedback for the provider, and
the model never sees it. The agent gateways use 👀 as a "got it, working"
sign. Only OpenClaw gives the reaction to the model as text.

## The meaning we chose

1. **The user reacts to an agent message: feedback the agent reads.** The
   agent sees the reactions once, on its next turn. 👍 means good. 👎 means
   wrong or unwanted. Other emoji show the user's mood. A reaction does not
   start a run. Reason: a reaction is quiet. A run costs money and the
   user did not ask for an answer. The next message is the right time.
2. **The agent can learn from it.** The row tells the model to keep a
   lasting preference in memory. The background review reads the same row
   in the transcript. No separate memory path.
3. **The agent shows 👀 on the user's message while it works on it.** The
   app draws it from the run state. The model pays no tokens. When the
   answer is there, the 👀 goes away: the answer is the receipt. We do not
   add ✅ to every message: that is noise in a chat where the answer follows
   at once.
4. **The agent can react with one emoji** (`react` tool), for a short
   acknowledgement instead of words: ❤️ for thanks, 👍 for ok. The emoji
   stays on the user's message, also after a reload.
5. **Hosted chats (no agent host):** no reactions yet. An optional feedback
   signal to the API server is not built. Reason: chats are end-to-end
   encrypted, so the server must not store message text, and a bare 👎 with
   no text helps nobody. If it comes, it sends only the model id and the
   emoji.

## What the model gets

The app collects the reactions on agent messages since the last task. The
newest state of each message wins. A reaction that the user takes back
before the next turn is not sent. At most 5 go into one turn.

They ride on the `task` frame as `reactions` (see "Frames"). The runtime
appends one `context` row after the prompt, with `source: "reaction"`.
Exact text:

```text
[reactions since your last reply]
👎 on "Here is the draft for the tweet…"
👍 on "Done, the routine runs daily."
Meaning: 👍 good, 👎 wrong or unwanted, other emoji show the user's mood. Do not mention or thank for them. After 👎, correct course now; save a lasting preference to memory.
```

- The quote is the start of the message: one line, at most 80 characters,
  `"` changed to `'`.
- Cost: about 40 tokens plus 20 per reaction, only on a turn that has
  reactions.
- The row is stored like the plan-mode row. A replay does not show it as a
  chip (`REPLAYED_CONTEXT_SOURCES` leaves `reaction` out): the badge on the
  message already shows the reaction.
- A message that steers into a running run does not carry the reactions to
  the model. They are lost for that turn.

## How the model reacts

Tool `react(emoji)`, in an agent's own thread only (the same rule as
`send_message`), and only in a run the user started (not a schedule, a job
or a mail run). `emoji` is an enum of the picker's 24 emoji
(`REACTION_EMOJI` in `agents/runtime/src/chuk_agents_runtime/reactions.py`
equals `kMessengerReactions` in `lib/features/chat/messages/messenger_context_menu.dart`).
One reaction per message; a new call replaces it. The tool does not end the
run. Cost: about 60 tokens of tool schema per request.

We use a tool and not a marker in the text: the app classifies output by
protocol, never by text patterns.

## Frames

App to host, on `task` (additive):

```json
{"type": "task", "prompt": "...", "session_key": "...",
 "reactions": [{"emoji": "👎", "excerpt": "Here is the draft for the tweet…"}]}
```

Only a task that has reactions carries the key. An old host ignores it.

Host to app (additive), stored as an `event` row first, so a replay sends it
again with `replay: true` and `mid`:

```json
{"type": "reaction", "emoji": "❤️", "target": "user",
 "session_key": "<key>", "run_id": "<run>", "sent_at": 1765400000.0}
```

`target: "user"` means the user's message of that run. An app that does not
know the frame ignores it.

## The app

- **Badge** (`lib/features/chat/messages/message_reaction_badge.dart`): one small badge that
  overlaps the bottom corner of the bubble: the end corner for the user's
  messages, the start corner for the agent's. The reader's own reaction has
  the app's selection fill (`m3.selection`, as the open chat in the
  sidebar) and a hairline in the accent colour. The same emoji from two senders
  shows a count. A ring in the page colour cuts it out of the bubble. No
  shadow.
- **Long press** (`lib/features/chat/messages/messenger_context_menu.dart`): the bubble in
  the thread is not painted while the menu shows its copy. Before, the
  blurred original showed around the copy as a coloured glow. The copy keeps
  the agent colour of the thread. The current pick in the emoji bar has the
  same selection fill in a circle.
- **State** (`lib/features/chat/services/chat_reaction_service.dart`): the own reaction per
  message (on the device), the feedback queue (on the device, until the next
  task), the agent's live reaction of the running turn. After the run, the
  replay puts the agent's emoji on the user row (`agentReaction` on
  `ChatMessage`).

## Rollout

The app part works with every host: 👀 and the badge need no host change.
The feedback and `react` need the new host code: restart the agent host
(`agents-manager`) after the update.

## Tests

- `agents/runtime/tests/test_reactions.py`: the context line, clipping, the
  `react` tool.
- `agents/executor/tests/test_reaction_frames.py`: the `reaction` frame.
- `test/services/chat_reaction_feedback_test.dart`: the feedback queue and
  the frame parser.
- `test/services/agents/agents_replay_reaction_test.dart`: the replayed
  reaction on the user row.
- `test/features/chat/messages/message_reaction_badge_test.dart`: the badge overlaps the
  bubble, own reaction marked, no shadow, the menu preview.
