# Voice call with tools: audit (2026-12-02)

Read-only audit. No code was changed. Line numbers are from `master` on
2026-12-02 (`chuk_chat` f8f57fab9, `api_server` working tree).

## 1. The scenario

The owner talks for a long time in a voice call. He describes a hall
(dimensions, doors, columns). Then he says:

1. "Make a picture of it." The assistant runs shell commands on a machine,
   renders an image (for example a 3D plan) and shows it.
2. "Label X." The assistant changes the image and shows the new version.
3. "Zip everything." The assistant zips the files and sends the zip into
   the chat.

The talk continues while the tools run. Images and files appear during the
call. Claude.ai voice mode cannot do this.

## 2. Current state

### 2.1 The voice worker has its own tools

The voice LLM (`glm-5.3-flash`, `api_server/voice/agent.py:109`) does not use
the text chat registry (`lib/features/tools/services/tool_registry.dart`). It has a fixed
Python toolset:

- `ALL_TOOLS`, `api_server/voice/tools.py:1415`: weather, web search, read
  page, news, calculate, time, currency, stock, place, list, reminder,
  picture (Wikipedia), open link, device location, voice change,
  `stay_silent`.
- `build_tools`, `tools.py:1437`: adds `delegate_task` only when the app
  says `delegate_available` (`tools.py:1455`; the app sets it at
  `lib/features/voice/voice_call_controller.dart:384`). Also `check_tasks` and
  `end_call`.

The worker has no shell, no files and no image tools of its own.

### 2.2 Real work goes through `delegate_task`

`delegate_task` (`tools.py:1331`) sends `chuk.delegate` RPC to the app and
returns at once (`api_server/voice/delegation.py:1-17`). The app gives the
task to the chat screen that owns the call
(`lib/features/chat/voice/voice_task_delegates.dart`):

- Normal chat: `ChatVoiceDelegate` (`voice_task_delegates.dart:134`). The
  task is a normal user message. The hosted model runs with the full text
  chat tool loop (`ToolCallHandler.forChat`,
  `lib/features/tools/services/tool_call_handler.dart:650`). The only shell there is the
  local `bash` tool in a sandbox folder on this device
  (`lib/features/tools/services/tool_registry.dart:1135`, `lib/features/tools/services/tool_executor.dart:866`).
  It does not reach a paired host.
- Agents thread: `AgentsVoiceDelegate` (`voice_task_delegates.dart:140`). The
  task goes over the relay to the host. The host has `run_command`, file
  tools and `run_python`
  (`agents/runtime/src/chuk_agents_runtime/tools.py:300`, `:578`) and
  `send_file_to_user`
  (`agents/runtime/src/chuk_agents_runtime/files_out.py`, max 8 MiB,
  max 4 files per call, `files_out.py:46`, `:56`).

So: **shell on the own PC or the Contabo box works today, but only when the
call runs in an Agents thread.**

### 2.3 Async without blocking speech: yes

- The tool returns "Task started" at once (`delegation.py` `started_line`).
  The prompt tells the LLM to keep talking
  (`api_server/voice/call_config.py:263-283`).
- The app answers with `chuk.task_result` when the turn ends. The worker
  speaks the result at the next quiet moment
  (`api_server/voice/agent.py:1329-1360`,
  `api_server/voice/background.py` `speak_when_idle`, waits max 120 s).
- Tasks of one chat run one after the other, not in parallel
  (`lib/features/chat/voice/voice_turn_queue.dart:3`). In an Agents
  thread a task can wait 30 min and run 60 min
  (`chat_voice_binding.dart:90-91`).

### 2.4 Images during the call: only hosted-model images

- The call stage shows cards (`ui.card`, `api_server/voice/ui_bridge.py`
  `card`). `delegate_task` puts a "Generating image" card when the task text
  has a word like "image" or "Bild" (`tools.py:1065-1081`, `:1366`).
- The app lifts images from a finished chat turn into the call
  (`chat_voice_binding.dart:466-479`). It reads only `generate_image` /
  `fetch_image` tool results, `<image>` blocks and the `images` field
  (`lib/features/voice/voice_image_cards.dart:59-72`).
- Image cards load only `http(s)` URLs (`voice_image_cards.dart:24-38`,
  `lib/features/voice/widgets/voice_call_stage.dart:249`, `:285`).
- A host file arrives as a `file` relay event
  (`lib/features/agents/relay/agents_relay_client.dart:4140`) and becomes a
  `sandboxArtifact` block with a local blob path
  (`lib/features/agents/storage/agents_run_ledger.dart:426`, `:1171`). The voice code
  never reads these blocks.

Result: a PNG that the host renders goes into the thread, but **it does not
appear on the call stage**, and the worker does not know that a picture
exists.

### 2.5 Files during the call: no

There is no card kind for a file (zip, PDF). The zip lands in the Agents
thread as an artifact. The call stage does not show it.

### 2.6 Transcript: yes, saved into the normal chat

Final voice turns are written as normal chat rows, also when the user moves
to another chat (`chat_voice_binding.dart:382-440`; screen side
`lib/features/chat/screens/chat_ui_desktop.dart:2109`). The worker keeps no
transcript of its own (`agent.py:1089`). Delegated tasks are normal user
messages, so the host and the hosted model see them.

### 2.7 Memory in a long call: weak

The voice LLM sees at most 13,500 characters
(`agent.py:250`, `_bounded_chat_context` at `agent.py:271`). It drops the
oldest user turns first. A long hall description early in a long call is
lost. The host sees only the delegated task texts, not the spoken talk.

## 3. Gaps for the scenario

| # | Gap | Where |
|---|---|---|
| G1 | Shell only in an Agents thread. A call in a normal chat cannot reach the paired host. | `tool_call_handler.dart:650`, `voice_task_delegates.dart:134` |
| G2 | Host images (`sandboxArtifact`, local blob) do not reach the call stage. | `voice_image_cards.dart:59-72`, `agents_run_ledger.dart:426` |
| G3 | Image cards accept only http(s) URLs, not a local blob path. | `voice_image_cards.dart:24-38`, `voice_call_stage.dart:285` |
| G4 | No file card on the call stage (zip, PDF). | `voice_agent_card.dart`, `voice_call_stage.dart` |
| G5 | The worker does not learn that a task made an image or file, so it cannot say "it is on your screen". | `agent.py:1342-1359` only parses `IMAGE:{url}` |
| G6 | Long call drops early facts (13,500 chars). The hall facts can be lost before "make a picture". | `agent.py:250`, `:271` |
| G7 | The host does not see the spoken talk, only task texts. "Label X" works only if the voice LLM writes a full task. | `delegation.py:1-17`, `call_config.py:263-283` |
| G8 | No progress during a long task (only the image loading card, by keyword). "3D plan" or "render" do not match the keywords. | `tools.py:1065-1081` |
| G9 | Tasks of one chat run one after the other. "Label X" waits for the render; the user cannot cancel a task by voice. | `voice_turn_queue.dart` |
| G10 | The host has no render stack by default (Blender, matplotlib, etc.). Not checked in detail. | host image / cloud box setup |

## 4. Work items

Size: S = less than 1 day, M = 1 to 3 days, L = more than 3 days.

| Item | Size | Fixes |
|---|---|---|
| W1: Lift `sandboxArtifact` image blocks of an Agents turn into the call as image cards. Add file-path support to the image card (`Image.file` or blob store reader). | M | G2, G3 |
| W2: Add a `file` card kind on the call stage (name, size, open/share). Same source as W1. | S | G4 |
| W3: In the task result, add a short list of produced files ("image hall.png shown, file hall.zip in chat"). Tell the worker in `announcement_for`. | S | G5 |
| W4: Keep a "call facts" note in the worker: the LLM writes key facts with a tool (`remember_fact`). The note stays in the system prompt and is never dropped. Add the note to every `delegate_task` text. | M | G6, G7 |
| W5: Send the call transcript (or the facts note from W4) with each delegated task to the host as context, not only the task text. | S | G7 |
| W6: Progress for delegated tasks: forward host `tool` and `status` events as `ui.tool` chips on the call stage. Use them for all tasks, not keywords. | M | G8 |
| W7: Voice "stop that task": `cancel_task` tool, app maps it to the thread Stop. Optional: let a second task steer the running host run instead of queueing. | M | G9 |
| W8: Let a normal chat call use the paired host: a `host` delegate path (route the task to the default agent thread) when the user has a host. | L | G1 |
| W9: Host render kit: a skill plus packages on the cloud box image (Blender headless or Python 3D plot, `zip`). Test the full scenario end to end with `scripts/agents_e2e_probe.py`. | M | G10 |

Order: W1, W2, W3 first (the picture and the zip become visible in the call).
Then W4/W5 (memory). Then W6/W7. W8 is only needed if the owner wants this
in normal chats; today he can start the call in an Agents thread.
