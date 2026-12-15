# Prompt cache: sections, MCP on demand, reminders (2026-12-02)

Follows `docs/GOTCHAS.md` ("Prompt cache: keep the prefix stable"). Source:
ideas #93-#99 and #109 in `docs/research/DEEPSEEK_HARNESS_DIFF_2026-12.md`.
Tests: `test/services/prompt_cache_sections_test.dart`.

**Old chats keep their bytes.** Every new behaviour is frozen in the chat's
snapshot (`PromptState`). A snapshot without the new field gives the old
request, byte for byte (test "a stored chat from before these changes").

- **Sections (#93).** The system prompt is built once from the snapshot.
  A changed source becomes a tagged note on the next user message, with
  only that section: `[memory updated]` now sends only the changed parts of
  SOUL / USER / MEMORY (`memoryUpdatedNote(before:)`), plus
  `[connectors updated]`, `[skills updated]`, `[mcp tools updated]`. A
  removed source sends its empty marker or a short retirement note.
- **Rebuild after compaction (#94).** The summary is written under the old
  system prompt (a continuation, cache hit). A new `CompactionRecord`
  carries `sys: 1`; the history builder then builds the system prompt from
  the state reached at the first kept message
  (`HistoryPromptContext.snapshot`), so updates whose notes were summarized
  away are in the prompt again. Records without the flag keep the first
  snapshot.
- **MCP tools on demand (#95, #3).** `lib/features/connectors/mcp/mcp_on_demand.dart`.
  A server over 30 tools or 20,000 characters of definitions registers
  `<id>__load_tools`; its tools are marked deferred. Native path only:
  `tools[]` holds the loader in its sorted place; the system prompt has a
  `## MCP TOOL CATALOG` (one line per tool, from the snapshot). A load adds
  the tools at the END of `tools[]`, in load order; they stay loaded for
  the chat (`TurnPromptContext.mcpLoaded`, collected by the history
  builder). A call of an unloaded catalog tool loads it. `find_tools` and
  the prompt-based path never show the loader. Snapshot field
  `mcpTools` null (older chat): every MCP tool stays in `tools[]`.
  Not done: a removed server still drops its loader and loaded tools from
  `tools[]` (one cache miss); the Anthropic `defer_loading` beta (#3) needs
  an API route that speaks it.
- **`<system-reminder>` frame (#98).** New snapshots set `reminders`: the
  notes and the `[Sent: …]` line go in one `<system-reminder>` block before
  the user text, and the system prompt explains it
  (`kSentStampSystemLineFramed`). The API emulator echo strips the block
  (`tool/emulator/src/script.dart`).
- **Time zone (#99).** `x_chuk.tz` (IANA, best effort,
  `lib/core/platform/local_time_zone.dart`) and `x_chuk.tz_offset_min`. Metadata,
  not prompt text. api_server: `ChukRequestMeta.local_now`
  (`chat/request_meta.py`); the chat route renders no time today.
- **Signed reasoning (#2, #96).** `lib/features/chat/prompt_cache/reasoning_replay.dart`:
  store blocks with model id and a SHA-256 chain digest of the request
  prefix; replay only to the same model and digest, else drop. It lives in
  the client because the client sends the whole history. Not wired yet:
  the api_server streams only reasoning text and drops `reasoning_details`
  (`routers/ai/multiplex.py`), so no block arrives to store.
- **MCP reconnect (#109).** `McpClient`: HTTP 404, or 400 naming the
  session, on a request that sent a session id starts a new session
  (backoff 500 ms doubling to 30 s, 6 attempts) and resends the rejected
  call once. A call that was waiting on the dropped session fails with
  `McpServerUnavailable`.
