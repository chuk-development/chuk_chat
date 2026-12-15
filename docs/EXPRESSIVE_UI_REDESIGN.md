# The expressive UI redesign (2026-09-09)

The app's UI was rebuilt in the Material 3 Expressive language of the reference
messenger in `~/git/messenager`. This note says what was taken over, what was
deliberately dropped, and where each piece lives, so the next session does not
have to re-derive it from the diff.

## The layer

`app/lib/ui/expressive/` is the design system. Nothing in it knows about the
relay, the roster or a chat; every screen builds on it.

| File | What it is |
| --- | --- |
| `shapes.dart` | `CookieShape` + `expressiveShapeFor(key)` — the scalloped blob silhouettes, picked from an identity key (the agent id), so an agent keeps one shape on every screen. |
| `motion.dart` | `MorphTap` (spring + shape morph on press), `ExpressiveButton`, `ExpressiveIconButton` (with `parked` for a feature that does not exist yet), `ExpressiveLoader`. |
| `staggered.dart` | `StaggeredItem` — the cascading list entrance. One controller with an `Interval`, never a `Future.delayed` (a pending timer fails a widget test). |
| `connected_group.dart` | The connected filter group (All / Unread) with the pill/square morph. |
| `feedback.dart` | `pillToast`, `expressiveSheet`, `SheetAction`. |
| `bubble_shape.dart` | `BubblePosition`, `bubbleRadius` — one connected group per run of same-sender messages. |
| `message_stamp.dart` | `MessageStamp`, `queueMarkFor` — the time in a bubble's corner plus the queue mark. No delivery ticks: see below. |
| `bubble_kind.dart` | The agent bubble's colour by what the turn IS: answer / work / delivery / problem. |
| `agent_face.dart` | `AgentFace` — the blob face with the picture, the accent and the presence dot; `agentAccent`, `kAgentAccents`. |
| `working_dots.dart` | The "working ●●●" indicator (the messenger's typing indicator, said honestly). |
| `agent_status.dart` | `AgentStatusLine` — the messenger's "Active now" line: the dot plus what the agent is working on right now (the running tool, or the task the host says it picked up), "Active now" when it is idle on a paired host, "Not connected" when there is no transport. |
| `waveform.dart` | `WaveformPainter` + `LiveWaveform` — rounded voice bars, used for the live microphone level. |
| `day_divider.dart` | `ChatDayDivider`, `dayLabel`, `sameCalendarDay` — the date chip between two days of a thread. |

Two stores carry the facts the redesign needed:

* `features/agents/roster/agent_profile_store.dart` — an agent's picture, colour,
  role and brief. The wire carries ids and NAMES only (`agent_create`,
  `agent_rename`, `agent_list`), so these live in `SharedPreferences` on this
  device, and the profile editor says so.
* `features/agents/thread/agent_read_marks.dart` — the last time the reader had a
  thread on screen. `unread == lastActivity > lastRead`. A dot, never a count:
  the app cannot know how many messages arrived while the reader was away.

## The screens

* **Phone inbox** (`features/agents/mobile/mobile_agent_list.dart`): title
  bar with the account face and an inline search, the All / Unread group with
  the real unread count, expressive rows (face, name, role tag, time, preview,
  unread dot), staggered entrance, long-press row menu.
* **Phone chat chrome** (`.../mobile_chat_chrome.dart`): back target, agent
  pill with the status line, and the messenger's two call targets with Agents's
  meaning — the voice call is parked, and the VIDEO call's slot is the
  agent's screen (the sandbox VNC view, `BrowserViewPage`), parked while it
  has none open. Then "more".
* **Agent profile** (`pages/agent_profile_page.dart` + `_edit_page.dart`):
  face, state, brief, schedule, session, manage block; the editor sets picture,
  colour, name (→ host), role and brief.
* **Day breaks** (`chat_ui_mobile.dart`, `chat_ui_desktop.dart`): one date chip
  where the day changes. A row without a timestamp gets none — an undated
  message is no evidence of a day.
* **Bubbles** (`features/chat/messages/bubble/layout.dart`): connected corner
  geometry, the time in the bubble's own corner, and an agent bubble with a
  colour per kind. The stamp sits on the LAST bubble of a run, not under every
  line of a burst. No delivery ticks anywhere: an agent reads every task it
  is given, so "delivered" and "read" answer nothing. The only mark left is the
  local queue — a clock while a message waits offline, an error glyph when the
  send gave up.
* **Desktop** (`features/agents/widgets/agent_roster_view.dart`, `features/agents/thread/agents_thread_header.dart`):
  the same faces and unread dots in the rail, and the same contact header —
  face, name, status line, parked call and the screen target — above the
  thread. The screen button left the shell's action row; the header's
  video-call slot is its one place now.
* **Theme** (`constants.dart`): the expressive emphasis (heavier display /
  headline / title / label weights) and the expressive FAB corner, layered on
  top of the existing colour and component themes.

## What was deliberately NOT taken over

The reference is a messenger between people. These have no meaning here and
were left out rather than faked: calls and the whole call UI (only the parked
button remains, and it says why), contacts and groups, saved messages, starred
and archived buckets, polls, wallpapers, message-body search across chats, and
"typing" (an agent "works", which the app can observe).

## Rules that fell out of it

* No delivery ticks. The user's call: whether a message "arrived" at an agent
  is not a question worth a glyph. What is left is the queue mark, which is
  about this device, not about the agent.
* "Active now" is a statement about the agent's own state: the dot plus the
  work in progress, read from the roster, the run ledger and the bound
  transport. Without a transport the line says "Not connected" rather than
  claiming an agent that cannot be reached is active.
* A parked feature keeps its place, looks disabled, and explains itself on tap.
  It is never wired to something fake.
* Profile fields that cannot reach the host are stored locally and labelled as
  such in the editor.
* No repeating animation may be inside a `pumpAndSettle` in a test — the
  preview goldens pump a fixed duration (see
  `test/platform_specific/mobile/mobile_preview_test.dart`).
