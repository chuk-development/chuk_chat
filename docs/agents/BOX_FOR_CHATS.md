# Cloud box as compute for normal chats (design, 2026-12-02)

Status: implemented 2026-12-02 (items 1-9, 11-14), not yet rolled out to
existing boxes (item 10). Wire contract: `docs/WIRE_CONTRACT.md`, "Chat
tools". Owner idea (2026-12-02): when a user
has a cloud box (`CLOUD_BOX_PLAN.md`), normal chats also use it to run
commands, render images, zip files, compile Typst and build HTML. The model
call stays on the hosted API.

Line numbers are from the tree on 2026-12-02 (chuk_chat `f8f57fab9`).

## 1. Routing today

### 1.1 Two loops, picked per chat

- `ChatOrigin.isAgentsThread(chatId)` decides the route
  (`lib/features/chat/storage/chat_origin.dart:56`). It is true only for chat ids
  that an Agents thread claimed (`claimAgentsThread`, `:65`).
- `ToolCallHandler.forChat(chatId)` gives the tool loop
  (`lib/features/tools/services/tool_call_handler.dart:649`). An Agents thread gets
  `AgentsToolCallHandler`. Every other chat gets the client loop
  (`_instance`).
- An Agents thread sends the whole task to the host through
  `AgentsChatTransport` (`lib/features/agents/thread/agents_chat_transport.dart:63`).
  The host owns prompt, history, tools and model call. The transport never
  emits `ToolCallsEvent` (header, lines 1-10). So the client loop is dead for
  that chat.
- A normal chat calls the hosted model over `/v2/ws`. Tool calls come back to
  the client. `ToolExecutor` runs them on the device
  (`lib/features/tools/services/tool_executor.dart:603-640`). It dispatches by `ToolType`
  (`lib/features/tools/models/client_tool.dart:53`: `builtin`, `mcp`, `chukdoo`).
- A tool can return files as chat content: `ToolExecutionResult.producedBlocks`
  (`tool_executor.dart:41-55`). `fetch_files` already returns a
  `ContentBlock.sandboxArtifact` (`tool_executor.dart:1366-1375`). This is the
  file card with a download button.
- Precedent: normal chats already have a shell tool. `bash`
  (`lib/features/tools/services/tool_registry.dart:1135`) runs on the local desktop in a
  folder the user picks (`lib/features/tools/handlers/platform_tools_native.dart:34,104`).
  It is offered only when that folder is set (`tool_executor.dart:500`).

### 1.2 The relay and the host

- App and host talk through the blind relay `wss://api.chuk.chat/v2/relay/ws`
  (api_server `routers/cowork/cowork_relay.py`). Every payload is a sealed
  frame. The server cannot read it.
- Host side: `party.py:565 _handle_frame` gives every sealed frame to
  `TaskServer.submit` (`agents/host/.../serve.py:215`). The Executor opens it
  and dispatches on `payload["type"]`
  (`agents/executor/.../executor.py:2284-2511`). There are many
  request/terminal kinds already: `attachment_put` -> `attachment_ack`
  (`:2368`), `mcp_probe` -> `mcp_tools` (`:2463`), `documents_list`,
  `checkpoints_list`. Only `task` (`:2511`) starts the agent loop and the
  model.
- App side: `AgentsRelayClient` has the same request/terminal pattern with a
  `Completer` and a timeout, for example `sendSkillProposalDecision`
  (`lib/features/agents/relay/agents_relay_client.dart:3635-3690`).
- One link per paired computer: `AgentsRelayLinks.linkFor(hostId)`
  (`lib/features/agents/relay/agents_relay_link.dart:158`). `isUp` (`:57`).
- The pairing knows the kind of computer: `AgentsHostKind.cloud` or `pc`
  (`lib/features/agents/pairing/agents_pairing_store.dart:71-83`). The box sets
  `AGENTS_HOST_KIND=cloud` (api_server
  `services/cloud_box/box_files/chuk-agents-host.service:25`).
- The link is open only while an Agents thread view holds it, or while
  `AgentsBackgroundLink` has queued work
  (`lib/features/agents/relay/agents_background_link.dart:1-22`). Two sockets of
  one device displace each other on the relay (same header).
- Host offline: the relay answers `executor_offline`
  (`cowork_relay.py:476-514`). There is no store-and-forward.
- Frame size: the host websocket takes frames up to 1 MiB
  (`cowork_webhooks.py:81-83`). Files use fragments: chunk 256 KiB, file max
  8 MiB (`agents/executor/.../protocol.py:184,1580`).

### 1.3 Smallest clean change (recommendation)

Keep the normal chat loop. Keep the model call on the hosted API. Add one new
tool type that runs on the box through the relay. No agent loop, no model and
no credits on the host for these calls.

1. **New wire kind `chat_tool`** (app -> host) with a terminal
   `chat_tool_result` (host -> app):

   ```json
   {"type": "chat_tool", "call_id": "...", "chat_id": "<id>",
    "tool": "run" | "write_file" | "read_file" | "get_files" | "typst",
    "args": {...}}
   {"type": "chat_tool_result", "call_id": "...", "ok": true,
    "stdout": "...", "stderr": "...", "exit_code": 0,
    "files": [{"name": "...", "mime_type": "...", "size": 0, "data": "<b64>"}]}
   ```

   The Executor handles it next to `mcp_probe` (`executor.py:2463`). It runs
   in a chat workspace environment (section 2), not in an agent sandbox. Big
   files use the existing fragment path.
2. **New `ToolType.computer`** in `client_tool.dart:53`. `ToolExecutor`
   sends these calls to a new `ComputerToolClient` (next to the MCP and
   Chukdoo branches, `tool_executor.dart:613-626`). The client picks the link
   of the `cloud` pairing, opens it if it is down (reuse the
   `AgentsBackgroundLink` idea: "a pending chat tool call" is work), sends
   the frame and waits on a `Completer` with a timeout.
3. **Tools for the model** (few, broad):
   - `computer_run(command, timeout_s)`: a shell command in the chat folder.
     The result lists new or changed files in `out/`.
   - `computer_write_file(path, content)` and `computer_read_file(path)`.
   - `computer_send_files(paths, zip_name?)`: puts files into the chat as a
     file card (`ContentBlock.sandboxArtifact`, same as `fetch_files`).
     Several files become one ZIP. Images also show inline.
   - `typst_compile` keeps its name and schema. Only its backend changes
     (section 3).
   HTML artifacts need no box: `create_artifact` (`tool_registry.dart:528`)
   stays. The box helps only when the HTML needs files that the box made
   (plots, data). Then the model reads them with `computer_read_file` and
   inlines them.
4. **Offer the tools only when they can work** (section 4): a `cloud`
   pairing exists, the add-on state is `running`, and the setting is on.

Why not send normal chats through `AgentsChatTransport`: then the host owns
the history and the model call. Normal chats lose the hosted features
(model picker, client tools, sync, fact check). That is a product change,
not a compute backend.

Why not let api_server call the box: api_server sees only sealed frames. It
cannot run a tool on the box without the app's device key. A server-side
path would break the end-to-end model.

## 2. Environment model

### 2.1 How others do it

Public behaviour, not checked in code:

| System | Unit | Life | Files back |
|---|---|---|---|
| Claude.ai code execution | one container per conversation | ends after idle time; files in the chat stay | files written to an outputs folder become chat files |
| ChatGPT code interpreter | one sandbox per conversation, `/mnt/data` | expires after about an hour idle; state is lost | download links in the answer |
| Our Agents host | one workspace per agent, not per chat (`agents/host/.../host.py:1456-1477`) | lives forever, git-versioned | `send_file_to_user` -> `file` event (`agents/runtime/.../files_out.py`, `protocol.py:78`) |

Our box sandbox: `AGENTS_SANDBOX_KIND=local` with
`AGENTS_LOCAL_ISOLATION=bwrap` (`chuk-agents-host.service:23-24`). bwrap
makes the whole file system read-only except the workspace, a private
`/tmp` and the session folder. It sets `no_new_privs`
(`agents/sandbox/.../bwrap.py:1-22`). With bwrap, background jobs end with
the command (same header).

### 2.2 Options

| Option | Good | Bad |
|---|---|---|
| Fresh workspace per chat, thrown away | clean, like ChatGPT | the user cannot go back to a chat a week later and continue; reinstall of packages every time |
| One shared workspace for all chats | simple | chats see each other's files; one chat can delete another chat's work; names collide |
| **Hybrid: one folder per chat, shared tools** | isolation per chat, files stay, no reinstall | needs cleanup and a quota |

### 2.3 Recommendation: hybrid

- **Location:** `/home/agent/chats/<h>/` where `<h>` is a hash of the chat id
  (not the raw id: no path tricks, no plain id on disk). Inside: `in/`
  (files the user attached), `out/` (files for the user), and free space.
- **Shared tools:** apt packages from setup (`cloud_init.py:89-122`),
  `~/venv` and uv tools and Node (`box_files/chuk-box-agent-tools`). These
  are read-only inside bwrap. A chat that needs another Python package
  installs it into `<chat>/.pkgs` (`pip install --target`) or a per-chat
  venv. `apt-user-install` stays for the Agents side.
- **Sandbox:** the existing local backend with bwrap, `workdir` = the chat
  folder (`make_environment("local", workdir=...)`,
  `agents/sandbox/.../factory.py:23`). Network on (the `agent` uid firewall
  allows only ports 22/53/80/443 out, `box_files/nftables.conf:100-104`).
  CPU and RAM caps come from `chuk-agent.slice` (CPUQuota 300 %, MemoryMax
  90 %). Per call: wall time 120 s default, 600 s max; output to the model
  cut at 16 KB.
- **No secrets:** chat tools get no vault, no `secrets.enc`, no account
  token, no agent memory. The Agents agents' workspaces are outside the
  bwrap mount. A normal chat must not reach Agents data.
- **Cleanup:** a host timer deletes chat folders not used for 30 days.
  Delete chat in the app sends `chat_tool` `{"tool": "forget"}` (best
  effort). Quota: 2 GiB per chat folder, checked after each call; at the
  limit the call fails with a clear message. `/home/agent` is its own
  filesystem (`box_files/chuk-box-setup:163-171`), so a full disk cannot
  stop the system.
- **Files back to the chat:** only through `computer_send_files` (or the
  automatic `out/` listing that the model then sends). The bytes go into the
  chat as encrypted attachments, the same as `fetch_files`. So the chat keeps
  its files when the box is gone. The model never gets the bytes.
- **Files into the box:** user attachments of the chat are copied to
  `in/` on the first `computer_*` call of a turn (reuse the chunked
  `attachment_put` path, `executor.py:2368,5024`).
- **Backups:** chat folders are in `/home/agent`, so the restic backup takes
  them. That is good for "continue later". Exclude `.pkgs` and caches.

### 2.4 Security

- The box runs as user `agent`, no root, no sudo (`cloud_init.py:10-12`).
  bwrap adds `no_new_privs`. This is the same trust as an Agents run.
- Prompt injection: a web page in a normal chat can now make the model run a
  command. Damage is limited to that chat folder, the network rules of uid
  2000, and the slice limits. No secrets are in reach.
- **Self-hosted PC:** do not offer chat tools on a `pc` host by default.
  There the local backend can run with isolation `none` (default of
  `resolve_isolation`, `bwrap.py:49-54`), which is the user's real account
  with all files. Allow it only when the host reports bwrap active, and
  only after an explicit setting.
- Money risk: abuse from a chat (mass mail, mining) hits the Contabo account.
  The existing nftables rules (SMTP, torrent, mining ports blocked) cover
  chats too, because the same uid runs them.

## 3. Typst

### 3.1 Server endpoint today

- `POST /v1/ai/typst/compile` (api_server `routers/ai/typst.py:225`), and
  the same function over `/v2/ws` (`routers/ai/multiplex.py:516,669`).
- Formats `pdf`, `svg`, `png`, `docx` (`main.py:1935`). `docx` runs
  `pandoc -f typst -t docx` with a Lua filter (`typst.py:118-140`).
- Limits: source 256 KB, output 10 MB, 15 s wall time, 20 calls a minute per
  user (`main.py:700,1928-1930`). Each call uses a new temp folder
  (`typst.py:99-117`). The wrapper `scripts/typst_sandbox.py` sets rlimits
  and drops to `nobody`.
- PDF layout check (page count, fill of the last page) with `pypdfium2`
  (`typst.py:180`). The client puts it into the tool result so the model
  can fix a page with only a few lines.
- Binaries: typst 0.13.1 and pandoc 3.9.0.2 from upstream releases
  (`Dockerfile:13-31`). Debian pandoc 3.1 has no Typst reader.
- Limit of the server path: only `input.typ` is in the temp folder. A
  document cannot use an image or CSV made in the chat. Packages
  (`@preview/...`) are fetched again on every call
  (`TYPST_PACKAGE_CACHE_PATH` = temp folder, `typst.py:116-117`).

### 3.2 Client callers (3)

- `typst_compile` tool -> `executeTypstCompile`
  (`lib/features/tools/handlers/typst_tools.dart:75`, dispatch
  `tool_executor.dart:894`). It stores the PDF as an encrypted attachment.
- Artifact panel export to pdf/docx (`lib/features/artifacts/widgets/artifact_panel.dart:292`).
- Artifact panel preview and backfill when no stored PDF exists
  (`artifact_panel.dart:1672`).

### 3.3 Compile on the box: what it needs

1. **Binaries in the box image.** Typst is not in Ubuntu 24.04 apt, and apt
   pandoc (3.1) has no Typst reader. So `TOOL_PACKAGES` cannot carry them.
   Add one root step to `box_files/chuk-box-setup` that downloads
   `typst-x86_64-unknown-linux-musl` and the pandoc tarball to
   `/usr/local/bin`, pinned to the same versions as the API `Dockerfile` and
   checked with SHA-256. Root-owned, so the agent cannot swap it. Roll out to
   existing boxes with `ops/cloud_box/fleet_patch.py`. Optional:
   `pypdfium2` in `~/venv` (`chuk-box-agent-tools`, `VENV_PACKAGES`) for the
   layout check.
2. **Agents view:** the agent already has `run_command`
   (`agents/runtime/.../tools.py:586`) and `send_file_to_user`. It needs only
   the binary and a seed skill "typst" (how to compile, how to check pages,
   how to send the PDF). There is no Typst code in `agents/` today.
3. **Normal chats with a box:** `typst_compile` sends
   `chat_tool {"tool": "typst"}` with source and format. The host writes
   `<chat>/doc.typ`, runs `typst compile --root <chat>` (so `#image("out/plot.png")`
   works), and returns the bytes plus the layout numbers. The client then
   does the same as today (attachment, artifact).
4. **Host capability:** the host reports `capabilities: ["typst", "pandoc-typst"]`
   in its status. A self-hosted PC without typst is not used for Typst.

### 3.4 Fallback rules

| Case | Where it compiles |
|---|---|
| Agents thread | box or PC, by the agent with the CLI |
| Normal chat, box up, chat already used `computer_*` tools or source names a file | box |
| Normal chat, box up, plain document | server (fast, about 1 s, no wake of the link) or box; start with server, measure |
| No box, box offline, suspended, or box call failed | server |
| Artifact panel preview, backfill, export | server (works on web, works when the box is gone) |

### 3.5 Can the server endpoint go?

No. Keep it. Reasons:

- Users without the add-on (the add-on is optional, `CLOUD_BOX_PLAN.md`)
  and all web users need it.
- The artifact panel compiles old Typst artifacts on open and on export.
  That must work when the box is off, reinstalled or cancelled.
- It is cheap: 15 s cap, rate limit, no state.

What can change: the server stays the default for plain documents. The box
is used when the document needs chat files or packages.

## 4. When the box is offline or missing

| Situation | What happens today | What must happen |
|---|---|---|
| No box, no pairing | nothing | `computer_*` tools are not in the tool list. `typst_compile` uses the server. |
| Box booked, state `setting_up` or `suspended` (`agents_cloud_box_api.dart:50-70`) | nothing | tools hidden; a short system note is not needed |
| Box paired but link down (no Agents view open) | link opens only for queued Agents work | the tool call opens the link (background link pattern), waits up to about 10 s for `paired` |
| Host offline (reboot 04:00, crash, update) | relay sends `executor_offline` (`cowork_relay.py:507-514`) | tool result `Error: your cloud computer is not reachable now`, `isError: true`. The model goes on without it. Typst falls back to the server. |
| Box goes offline during a long command | the call waits until the timeout | timeout gives an error result. The command is killed on the host when its own limit ends. |
| Files already sent | — | stay in the chat (encrypted attachments). No box needed to open them. |
| Chat folder gone (30-day cleanup, box released, new box after downgrade) | — | the next call makes a new empty folder. The tool result says "the folder was empty, earlier files are only in the chat". |
| Several paired computers | — | use the `cloud` pairing. With two boxes (not possible today): the newest. |
| Self-hosted PC only | — | off by default (section 2.4) |
| Prompt cache | — | the tool list changes when the box comes and goes. Keep the `computer_*` tools in the list while a box is booked, even when it is offline, and return the error. This keeps the prompt stable. |
| Web build | not checked | check that the relay link works on web before the tools are offered there |

## 5. Work items

| # | Item | Repo | Size |
|---|---|---|---|
| 1 | Wire contract `chat_tool` / `chat_tool_result` in `docs/WIRE_CONTRACT.md` and `agents/executor/.../protocol.py` | chuk_chat | S |
| 2 | Host: chat workspace manager (`~/chats/<hash>`, bwrap env, no secrets, quota, timeouts) and the `chat_tool` handler in `executor.py` | chuk_chat/agents | M |
| 3 | Host: cleanup timer (30 days idle) and `forget` | chuk_chat/agents | S |
| 4 | Host: report `capabilities` (typst, pandoc-typst, bwrap active) in status | chuk_chat/agents | S |
| 5 | App: `ToolType.computer`, `ComputerToolClient` (pick `cloud` link, open on demand, Completer, timeout, fragments) | chuk_chat | M |
| 6 | App: the four `computer_*` tools in `tool_registry.dart`, results as `sandboxArtifact` blocks, availability gate | chuk_chat | M |
| 7 | App: copy chat attachments to `in/` on first use per turn | chuk_chat | S |
| 8 | App: setting "Use my cloud computer in chats" (default on with a box; PC only with bwrap and opt-in) | chuk_chat | S |
| 9 | Box image: typst + upstream pandoc pinned with SHA-256 in `chuk-box-setup`; `pypdfium2` in `~/venv`; tests in `tests/test_cloud_box_cloud_init.py` | api_server | S |
| 10 | Fleet roll-out of item 9 to existing boxes (`fleet_patch.py`) | api_server | S |
| 11 | `typst_compile` backend switch with the fallback table (3.4) | chuk_chat | S |
| 12 | Seed skill "typst" for Agents | chuk_chat/agents | S |
| 13 | Exclude `chats/*/.pkgs` and caches from the box backup | api_server | S |
| 14 | Tests: host handler (bwrap fence, quota, timeout, no secrets), client gate and fallback, offline path | both | M |
| 15 | Later, optional: store-and-forward or "waking" in the relay is not needed for Contabo (box runs 24/7) | — | — |

## 6. Implementation notes (2026-12-02)

- Host: `agents/host/src/chuk_agents_host/chat_tools.py`. The executor hands
  `chat_tool` to the host hook `on_agent_frame` on a thread
  (`Executor._handle_chat_tool`). Capabilities go out in `host_route`.
- App: `lib/services/computer/` (`computer_availability.dart` = the gate,
  `computer_tool_client.dart` = relay call, `computer_tools.dart` = tools,
  attachments, Typst switch), setting
  `lib/features/settings/services/computer_in_chats_setting.dart` (Settings >
  Personalization, Agents build only).
- Box image (api_server): `services/cloud_box/box_files/chuk-box-doc-tools`
  holds the typst and pandoc versions and SHA-256 sums. Setup runs it; the
  fleet patch sends the same file. Backup: `chats/*/.pkgs`, `.cache`,
  `.venv` are excluded.
- Item 10, roll-out to existing boxes (not run yet). On dps, in
  `/opt/cloud-box-ops`:

  ```
  docker compose build backup
  docker compose run --rm fleet-patch python -m ops.cloud_box.fleet_patch --command doc-tools --dry-run
  docker compose run --rm fleet-patch python -m ops.cloud_box.fleet_patch --command doc-tools
  ```

  It also reboots a box that has `/var/run/reboot-required`. Existing boxes
  keep the old backup stream script until it is copied again. The host code
  (`chat_tools.py`) reaches a box with the normal agents-host update.
- Not done: images from `computer_send_files` show as a file card; the card
  decides the inline preview. The web build gets no tools (no Agents build).
  Typst on the computer is used only by the `typst_compile` tool; the
  artifact panel preview and export stay on the server (table 3.4).
