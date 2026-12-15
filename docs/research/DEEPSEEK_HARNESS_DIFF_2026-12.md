# deepseek-harness: changes from 2026-11-03 to 2026-11-28

Source: https://github.com/deepseek-ai/deepseek-harness (MIT). Local clone:
`_scratch/ext/deepseek-harness` (gitignored). Do not run code from it.

- Old analysis: commit `8bd07339` (2026-11-03), written up in
  [`DEEPSEEK_HARNESS_IDEAS.md`](DEEPSEEK_HARNESS_IDEAS.md) (ideas 1 to 92).
- New read: commit `841f76d3c5` (2026-11-28), release `dsh 0.2.3-alpha.3`.
- Size of the gap: 30,119 commits, 549 first-parent commits, 438 merged pull
  requests, 11,965 files changed (+688,903 / -166,063 lines).
- Releases in the gap: `0.2.2-rc.2` (11-11), `rc.3` (11-13), `rc.4` (11-17),
  `rc.5` (11-18), `0.2.3-alpha.1` (11-21), `alpha.2` (11-22), `alpha.3` (11-28).

How to read this file:

- Paths are relative to the harness repo.
- A hash is the merge commit (first parent) that brought the change.
  Look at it with `git diff <hash>^1 <hash>`.
- `docs/upgrade-guide/<version>/<topic>/guide.md` is the harness changelog.
  Each guide states one change and its migration. This file cites them.
- Target: **C** = Flutter client, **API** = `api_server`, **AG** = Agents
  (Python under `agents/`). Effort: S / M / L. Priority: P1 (do first),
  P2, P3.
- This file lists only items that are new, or that change an item in the old
  list. "Extends #N" points to the old item.

## 1. Summary

### 1.1 What the period was about

The team worked on six areas:

1. **Session store and recovery.** SQLite persistence, an inbox that gives
   back claimed input after a crash, request-id deduplication, a manual
   "Continue generating" action.
2. **Prompt cache.** System prompt updates by section, deferred system
   rebuild after compaction, thinking-signature prefix binding, MCP tools
   loaded on demand.
3. **Agents UX.** Session panel, shared read/unread state, side
   conversations, cross-session messages, Timeline (task tree with progress
   and timed reports), action cards from answer blocks.
4. **Error codes.** Every tool failure and every LLM failure now has a
   stable `name` and `code`. Retry policy is a list of these codes.
5. **Programmatic tool calling (PTC).** The model writes a TypeScript
   program that calls tools (`run_code`). The Python runtime was removed.
   The persistent scoped REPL is now the default.
6. **Product surface.** Connectors (Notion, Linear, Feishu, DingTalk, WeCom,
   Tencent Docs, Tencent Meeting), IM automation, Computer Use for Windows,
   Office documents, read-aloud, cloud speech recognition, remote browser
   pairing.

### 1.2 New packages and apps

Test fixtures under `apps/web/tests/fixtures/` are not listed.

| Path | Purpose |
|---|---|
| `apps/desktop-publisher` | Separate workspace that publishes desktop releases (rollout percent, website upload). |
| `packages/account/deepseek-account` | Account service (moved from `packages/credentials/`). |
| `packages/account/deepseek-auth` | `ctx.deepseekAuth`: picks API key or account sign-in per request and releases the right headers. |
| `packages/client/config` | Host configuration synced to the browser through plugin config. |
| `packages/client/remote-connection` | QR login, private login link, and owner-approved pairing of a new browser. |
| `packages/client/script-realm` | Interface for running a client package in its own JavaScript realm. |
| `packages/client/script-realm-iframe` | Realm provider that uses one `iframe` per isolated package. |
| `packages/client/ui-account-notifications` | Account notifications in their own sidebar row. |
| `packages/client/ui-action-cards` | Draws an action card below a finished answer. |
| `packages/client/ui-connector-account` | Shared UI to connect a connector account on the Plugins page. |
| `packages/client/ui-creation-recommendations` | Suggested "create" tasks (moved out of experimental). |
| `packages/client/ui-plugin-recommendations` | Suggested plugins and connectors (moved out of experimental). |
| `packages/client/ui-responsive` | Shared responsive layout properties. |
| `packages/client/ui-session-panel` | Floating panel with facts about the current Session (docks beside the transcript). |
| `packages/client/ui-session-status` | One status table per Session: running, pending interaction, unread. Host keeps read records. |
| `packages/connector/cli-account` | Account kit shared by CLI-app plugins. |
| `packages/connector/{dingtalk,feishu,linear,notion,tencent-docs,tencent-meeting,wecom}` | Connector plugins with sign-in on the Plugins page. |
| `packages/connector/upstream-skills` | Downloads upstream skills per profile at a pinned commit. |
| `packages/core/tool-registry-native` | Root tool registry for normal provider tool calls (replaces `core/tool-executor-native`). |
| `packages/core/tool-registry-ptc` | Root tool registry for `run_code` programs (replaces `core/tool-executor-ptc`). |
| `packages/document/office-kit` | LibreOffice Kit and Poppler render/convert backend (replaces `document/office-to-pdf`). |
| `packages/document/tool-document` | `document_render`, `document_convert`, `document_recalculate` tools. |
| `packages/experimental/client-ui-connectors` | "Connectors" tab, also for custom MCP servers. |
| `packages/experimental/client-ui-office-frame-forwarding` | Office preview through forwarded native frames. |
| `packages/experimental/client-ui-read-aloud` | Speaker button that reads a reply aloud. |
| `packages/experimental/client-ui-sidechat` | `/side` command: fork into a side conversation in the right sidebar. |
| `packages/experimental/cua-mcp` | Serves Computer Use to MCP clients. |
| `packages/experimental/cua-windows` | Computer Use provider for Windows (UI Automation). |
| `packages/experimental/deepseek-chat-import` | Imports a DeepSeek chat export ZIP as Sessions. |
| `packages/experimental/environment` | Runs a tool's file and process work on another machine through a small daemon. |
| `packages/experimental/environment-local` | Local transport for `environment`. |
| `packages/experimental/environment-ssh` | OpenSSH transport for `environment` (host key pinning). |
| `packages/experimental/environment-ssh-config` | Finds hosts from `~/.ssh/config`. |
| `packages/experimental/forge-gitlab` | GitLab merge requests in the review page. |
| `packages/experimental/frame-forwarding` | Native process frames shown in the desktop window without pixel copies. |
| `packages/experimental/im` | IM automation host (durable intake, sessions per chat, receipts). |
| `packages/experimental/im-bundle` | Complete IM profile. |
| `packages/experimental/im-session-commands` | `/stop`, `/clear`, `/new`, `/status`, `/help` in IM chats. |
| `packages/experimental/llm-mock` | Keyless mock model for previews and tests. |
| `packages/experimental/office-frame-forwarding-bundle` | Bundle for the Office frame preview. |
| `packages/experimental/read-aloud` | Host side of read-aloud: one TTS segment per request. |
| `packages/experimental/read-aloud-bundle` | Bundle for read-aloud. |
| `packages/experimental/sandbox-policy-git` | Grants a linked worktree's `.git` directory to the Session that works in it. |
| `packages/experimental/speech-to-text-deepseek` | DeepSeek cloud speech recognition. |
| `packages/experimental/terminal-panel` | Agent terminal tools in visible sidebar terminals. |
| `packages/experimental/text-to-speech` | TTS service interface. |
| `packages/experimental/text-to-speech-deepseek` | DeepSeek TTS provider. |
| `packages/experimental/timeline` | Task tree with weighted progress, timed reports, discussions. |
| `packages/extensions/creation-recommendations` | Host side of creation recommendations. |
| `packages/extensions/plugin-recommendations` | Host side of plugin recommendations. |
| `packages/host/authentication-desktop` | Desktop browser authentication provider. |
| `packages/host/authentication-token` | Token browser authentication provider. |
| `packages/interaction/action-cards` | Reads `action-card` blocks from answers (moved out of experimental). |
| `packages/mcp/mcp-account` | OAuth accounts for MCP servers, with background refresh. |
| `packages/session-query/tool-session-list` | Read-only tools that list Workspaces and Sessions. |
| `packages/session/session-persistence-sqlite` | SQLite Session store: events as rows, compressed frames, cold archive. |
| `packages/session/tool-session-control` | `session_send_message`: an Agent sends a message to another Session. |
| `packages/shared-texture/shared-texture` | Desktop shared texture interface and transport. |
| `packages/util/error` | Dependency-free `HarnessError` base class. |
| `packages/util/ripgrep` | Bundled ripgrep access. |
| `packages/util/text-search` | Shared multilingual fuzzy filter for search lists. |

### 1.3 Removed or renamed packages

| Old path | What happened |
|---|---|
| `packages/api/account-controller` | Merged into the account service (`d51d623bfc`). |
| `packages/credentials/deepseek-account`, `deepseek-account-platform` | Moved to `packages/account/`. |
| `packages/core/tool-executor-native`, `tool-executor-ptc` | Renamed to `core/tool-registry-native`, `core/tool-registry-ptc`. |
| `packages/document/office-to-pdf` | Replaced by `document/office-kit`. |
| `packages/experimental/ptc-runtime-python` | Removed. PTC is TypeScript only (`1848364e29`). |
| `packages/experimental/{action-cards,client-ui-action-cards}` | Moved to `interaction/action-cards`, `client/ui-action-cards`. |
| `packages/experimental/{creation,plugin}-recommendations` and client UIs | Moved to `extensions/` and `client/`. |
| `packages/experimental/personalized-recommendations` | Removed. Built-in feature now, on by default. |
| `packages/client/ui-settings-plugins`, `ui-settings-plugin-inventory` | Plugin settings moved to the Plugins page (`5637684234`). |
| `packages/session/tool-working-directory` | Removed. The Host moves the workspace root (`887ec5cf4a`). |
| `agent-preset/skills/cordis-plugin-development` | Merged into the `dsh-doc` skill (`03e70034e6`). |

## 2. New features and changed defaults

### 2.1 Model, cache and context

| Change | Old | New | Evidence |
|---|---|---|---|
| System prompt updates | Whole prompt sent again when one part changed | Only changed **sections** are appended as `system/message`; unchanged sections send nothing; a removed source sends one retirement notice | `.agents/notes/implemented/architecture/2026-10-21-section-based-system-updates.md`, `docs/upgrade-guide/v0.2.2-rc.5/system-prompt-integrations/guide.md`, `101f26de4e`, `f9652b8b4f` |
| System prompt after compaction | Rebuilt at compaction time | Rebuild is deferred to the next model attempt; the summarizer keeps the old logged instructions so its request stays a cache hit | `.agents/notes/implemented/architecture/2026-11-09-deferred-system-compaction.md` |
| Thinking replay (Anthropic routes) | Signed thinking dropped on model switch | Also dropped when the request prefix changed (compaction, pruning). A SHA-256 chain digest of the prefix is stored per response | `packages/llm/llm-pi-ai/src/prefix-binding.ts`, `1e0ca162d9` |
| Compaction model | Latest request header model | The model that produced the latest assistant message. A new model is used only after it answered once | `packages/compaction/compaction-basic/src/answered-route.ts`, `ff825c2c7b` |
| Fork prefix | Child reopened the parent | Child history comes from the caller; SQLite stores the parent source before `create()` returns; the shared fork waits for the parent prefix to persist | `docs/upgrade-guide/v0.2.2-rc.3/session-fork-source/guide.md`, `e50e24de40` |
| MCP tool definitions | Every tool of every server in every request | Opt-in `toolLoading: on-demand`: one `mcp__<server>__load_tools` tool plus a one-line catalog in a system prompt section; loaded tools go into the agent's own scope | `packages/mcp/mcp-client/src/tool-loading.ts`, `.agents/notes/implemented/feature/2026-10-08-mcp-on-demand-tool-loading.md`, `4426ed85bd` |
| Time context | Plain user message | Wrapped in `<system-reminder>`; reading kept in `source.sections[0].text` | `packages/context/time-context/src/index.ts`, `docs/upgrade-guide/v0.2.3-alpha.2/time-context-reminder/guide.md`, `085b5cbe11` |
| Runtime context | Plain text | Wrapped in `<system-reminder>`; first snapshot "introduces", later ones "replace" | `docs/upgrade-guide/v0.2.2-rc.1/runtime-context-reminders/guide.md` |
| SDK prompt time zone | `unavailable` | Zone passed with the prompt, else the process zone | `docs/upgrade-guide/v0.2.2-rc.5/sdk-prompt-time-zone/guide.md`, `c68faa601f` |
| Request attribution headers | Session id only | Adds `x-dsh-session-type` and `x-dsh-subagent-parent-session-id` for subagent requests; route credentials are spread last so a plugin header cannot replace the token | `packages/llm/deepseek-llm-api-extensions/src/types.ts`, `packages/session/session-log-deepseek/src/index.ts`, `93d9ded727` |
| User-Agent | Fixed | Names the booted profile | `ce6ab42635` |
| Web search on DeepSeek models | DeepSeek Search API for all models | "Automatic": DeepSeek models use server-side Messages search; others keep the Search API | `docs/upgrade-guide/v0.2.2-rc.4/web-search-deepseek-model-default/guide.md` |
| Model listing cache key | Hash of one credential string | Hash of all auth headers | `packages/llm/llm-deepseek/src/listing-cache.ts` |

### 2.2 Images and files

| Setting | Old | New | Evidence |
|---|---|---|---|
| `filesApiTimeoutMs` (DeepSeek Files upload) | 60,000 ms | 20,000 ms. After a timeout, the next request that needs an upload sends inline images. Each further timeout doubles the number of skipped requests. A success resets the count | `packages/llm/llm-deepseek/src/defaults.ts`, `docs/upgrade-guide/v0.2.2-rc.2/deepseek-files-timeout/guide.md`, `7d690b9689` |
| `fileUploadConcurrency` | not configurable | 3 (max 3) | `defaults.ts` (`MAX_FILE_UPLOAD_CONCURRENCY`), `d5974a9eda` |
| `fileUploadMaxRetries` | none | 2 extra attempts after HTTP 429 or quota recovery (max 2) | same |
| `fileUploadRetryDelayMs` | none | 500 ms | same |
| `imageMaxBytes` | soft target | Renamed `imageTargetBytes` (default 2 MiB). New hard cap `MAX_IMAGE_BYTES` = 32 MiB | `docs/upgrade-guide/v0.2.2-rc.5/pi-image-resize-defaults/guide.md`, `139c84202d` |
| Image encoder | Quality ladder only | Quality ladder 85/75/60, then smaller dimensions only when the smallest output is above the hard cap. Each step starts from the saved source. A cap that cannot fit 1x1 fails with `IMAGE_REQUEST_TOO_LARGE` | same |
| `requestImageBudgetCount` (pi routes) | none | 20. Hard cap per image = min(`requestImageMaxBytes`, `3 * floor(maxRequestImageBytes / (4 * count))`) = 0.75 MiB by default | same |
| `requestImageMinShrinkFactor` / `requestImageByteHeadroom` | none | 1.1 / 0.95 | same |
| Refusal stop (`stop_reason: refusal`) | `MALFORMED_RESPONSE` | `CONTENT_REFUSED`, with the provider explanation. Usage is reported before the error (billed tokens) | `packages/llm/llm-deepseek/src/translate.ts`, `docs/upgrade-guide/v0.2.2-rc.3/deepseek-refusal-code/guide.md` |

### 2.3 Retry, errors, timeouts

| Change | Old | New | Evidence |
|---|---|---|---|
| Default retry policy | 5 retries, 500 ms doubling to 10 s, 10% jitter; codes `EMPTY_RESPONSE`, `RATE_LIMIT`, `SERVER`, `TIMEOUT`, ... | Same numbers. Adds `INVALID_TOOL_ARGUMENTS` to the retryable codes | `packages/llm/llm/src/retry-policy.ts`, `docs/upgrade-guide/v0.2.3-alpha.2/invalid-tool-arguments-code/guide.md`, `1cb8a494dc` |
| Failure code table | Free strings | `LLM_FAILURE_CODES` with 54 codes; entries with `retryChoice: true` can be picked in the retry policy UI (`EMPTY_RESPONSE`, `INVALID_TOOL_ARGUMENTS`, `MALFORMED_RESPONSE`, `QUOTA`, `RATE_LIMIT`, `SERVER`, `STREAM_CLOSED`, `TIMEOUT`, `TRANSPORT`) | `packages/llm/llm/src/error.ts` |
| Retry policy in settings | Config file only | Editable per provider in Models settings; schema holds field bounds | `7be4511492` |
| `Retry-After` | Parsed inline | `retryAfterMs()` accepts seconds or an HTTP date; non-positive values are ignored | `packages/llm/llm-deepseek/src/transport.ts` |
| pi-ai failure class | Message text | Leading HTTP status first | `cc215d9e82` |
| Tool failures | Free text | Every tool (shell, fs, jobs, sandbox, MCP, web, skill, plan, subagent, ...) returns a structured `name` + `code` | `docs/error-handling*`, `184fcae02d`, `b43fcce60e`, `74ae5f0da9`, `0b8ee3b709`, `bc45c6c17c` |
| Web fetch transport errors | One generic error | TLS, DNS, reset and timeout causes map to stable `WebError` codes plus a short model-visible summary | `packages/web/web-fetch-http/src/transport-failure.ts`, `2ec306eacb` |
| MCP Streamable HTTP | Reconnect only on transport close | Also on HTTP 404, or HTTP 400 that names the session. A call the server rejected did not run, so it is sent once more on the new session. Backoff 500 ms doubling to 30 s | `packages/mcp/mcp-client/src/connection.ts`, `1973f61547` |
| Workspace changes git command | 30 s timeout | 3 s; a slow repo records no change card for that turn | `docs/upgrade-guide/v0.2.3-alpha.2/workspace-changes-timeout/guide.md`, `70eff03284` |
| Timeout policy | Read the registered tool | Reads the budget of the definition that the call resolved | `packages/guard/timeout-policy/src/index.ts` |
| PTC stop (retained REPL) | Timeout cleared all variables | Cooperative stop; variables survive; `stopGraceMs` = 3000 | `docs/upgrade-guide/v0.2.2-alpha.2/retained-ptc-timeout/guide.md` |
| PTC output limit | Overflow ended the program | Output after `maxOutputBytes` is dropped; the program continues; `outputTruncated: true` | `docs/upgrade-guide/v0.2.2-rc.3/ptc-output-limit/guide.md`, `327d5de8d6` |
| PTC tool-call count | Unbounded | Total tool calls per program limited by the timeout budget | `b0dd2f044e` |
| PTC default mode | `per-call` | `persistent-in-memory` with a scoped REPL | `docs/upgrade-guide/v0.2.2-rc.5/ptc-default-scoped-repl/guide.md`, `fd5037037a` |

### 2.4 Tools, sandbox, permissions, subagents

| Change | Old | New | Evidence |
|---|---|---|---|
| `apply_patch` | Off in all shipped compositions | Follows `edit`: on wherever `edit` is on | `docs/upgrade-guide/v0.2.3-alpha.2/apply-patch-default-on/guide.md`, `7c6e48035c` |
| Read-only tools | Exclusive | Declared concurrency-safe (run in parallel) | `2c37d513ed` |
| `sandbox_permissions` weaker than current | Opened an approval | Accepted as a no-op | `packages/sandbox/sandbox/src/escalation.ts`, `dad92aacba` |
| Linked git worktree | `.git` dir outside the write root | Granted to the Session that works in the worktree | `packages/experimental/sandbox-policy-git`, `e995f24c38` |
| Permission on resume (SDK) | Fixed at creation | Can be overridden when a Session resumes | `e198ef07b3` |
| `interrupt_agent` tool | On | Off in all built-in presets; plugin default still `true` | `docs/upgrade-guide/v0.2.2-rc.1/subagent-interrupt-default/guide.md`, `6cc45f22bd` |
| `list_agents` result | Array of members | `{ running, limit, agents }`; capacity line first; capacity is shared across the tree | `docs/upgrade-guide/v0.2.2-rc.5/list-agents-capacity/guide.md`, `d72d80bea7` |
| Subagent model | Chosen at start | Live setting read at each call; default subagent model on the Plugins page | `10a0b26af2`, `315d12af70` |
| Repeat-call reminder | Counted all calls | Nested calls (inside `run_code`) do not count; new `restartCountAfter` patterns (waits, job reads) end the chain | `packages/guard/repeat-tool-reminder/src/index.ts`, `3a0d5f0d0b`, `ed203fb7dc` |
| Todo reminder | none | Opt-in. After 64 assistant messages without a todo write, inject the list (max 16,384 chars, centred on the first open item) | `packages/todo/tool-todo/src/reminder.ts`, `88e9fa20cd` |
| Working directory | `working_directory` tool | Tool removed; Host moves the workspace root; sandbox and file views follow it | `887ec5cf4a`, `792cc9b967` |
| Action cards | `propose_action` tool | Fenced `action-card` block at the end of the answer; no tool | `docs/upgrade-guide/v0.2.2-rc.3/action-card-blocks/guide.md`, `5935214e93` |
| Silent empty `catch` | Allowed with baseline | Rejected by CI; legacy baseline retired | `303bcb4137`, `843fc0fa24` |

### 2.5 Session store and recovery

| Change | Evidence |
|---|---|
| SQLite store (opt-in): JSONL imports on first open; one writer per Session, readers share the file | `packages/session/session-persistence-sqlite/README.md`, `9c8d8c3932` |
| Events stored as compressed frames, then as rows with derived tables (SQL over tokens, tool calls, compactions) | `61194acc66`, `28a2442748` |
| Short frames merged inside the append transaction; event loop yields after each commit; concurrent batches commit together | `07ad3a4dc5`, `b8ad4dc7f5`, `37a63b6dc9` |
| Cold archive: Sessions idle for `coldAfterDays` (30) become one Zstandard level-12 frame; `open()` restores them | `packages/session/session-persistence-sqlite/src/cold.ts`, `.agents/notes/implemented/architecture/2026-11-26-sqlite-cold-sessions.md`, `9d2a72ff0f` |
| Inbox gives back input that was claimed before `step/start` (stop, pre-step failure, crash); resume restores it | `packages/core/agent-loop/src/inbox.ts`, `.agents/notes/implemented/architecture/2026-11-24-inbox-returns-claims-for-an-unopened-step.md`, `da3ba0f245` |
| Prompt request-id deduplication survives claim and removal, and is checked again after async attachment work | `packages/api/session-controller/src/commands.ts`, `f1b3487a51` |
| Manual "Continue generating" after a transient failure | `packages/api/session-controller/src/continuation.ts`, `2cee373847` |
| Agent loop drains work after cancellation failures | `e49a941d65` |
| SDK reports why an agent was disposed (runtime shutdown, server shutdown, loop unload) | `packages/sdk/server/src/process-events.ts`, `0750436cb4` |

## 3. Ideas for chuk_chat (continues from 92)

Each item: what the harness does, why it helps us, where it goes, effort,
priority. Priority focus: (a) prompt cache and token cost, (b) bad mobile
networks, (c) Agents UX.

### 3.1 Prompt cache and token cost

**93. Section-based system prompt updates.** Extends #4.
- Harness: each instruction source registers a named section. Before a
  model attempt, the loop compares each section with the text already in
  the log. Unchanged sections send nothing. A changed section is appended
  as one `system/message` with only that section. A removed source sends
  one short retirement notice. Message 0 never changes.
  `.agents/notes/implemented/architecture/2026-10-21-section-based-system-updates.md`,
  `packages/core/system-prompt`, `101f26de4e`.
- Why: our system prompt has many independent parts (skills catalog,
  tool rules, memory, persona, MCP list). Today one changed part rebuilds
  the whole prompt and breaks the cache from byte 0. With sections, only
  the tail grows.
- Where: C (`lib/features/tools/services/tool_prompt_builder.dart`), AG
  (`agents/runtime`, prompt assembly). API passes the extra system
  messages through.
- Effort M. Priority **P1**.

**94. Defer the system rebuild after compaction.**
- Harness: compaction summarizes under the *old* logged instructions (so
  the summary request is a cache hit). The next real model attempt then
  rebuilds the full system prompt once and clears the old section updates.
  `.agents/notes/implemented/architecture/2026-11-09-deferred-system-compaction.md`.
- Why: pairs with #93 and #5. It keeps the compaction request cheap and
  keeps the new prompt clean.
- Where: C + AG. Effort S. Priority P2.

**95. MCP tools on demand: loader tool plus catalog.**
- Harness: a server marked `toolLoading: on-demand` registers one tool
  `mcp__<server>__load_tools`. A system prompt section lists each tool
  name with the first line of its description (capped). The model loads
  the tools it needs. Loaded tools go into that agent's scope only.
  Reconnects re-register loaded tools. Subagents, forks and resumed
  Sessions start with none loaded. Measured case: Notion's hosted server
  has 46 tools, about 214,500 characters of definitions; one input schema
  alone is about 83,000 characters.
  `packages/mcp/mcp-client/src/tool-loading.ts`,
  `.agents/notes/implemented/feature/2026-10-08-mcp-on-demand-tool-loading.md`,
  `4426ed85bd`.
- Why: our MCP connectors (`lib/features/connectors/mcp/`) send all tool schemas in
  every request. A big server costs more than the conversation. The
  catalog sits in a system section (#93), so it changes only when the
  server's tool list changes. Rejected alternatives in the note are useful:
  a proxy `call_mcp_tool` loses schemas; the catalog in the tool
  description breaks OpenAI's 1024-char limit.
- Where: C (MCP connectors), AG (runtime already has `tool_search`;
  reuse the same idea for MCP servers). Effort M. Priority **P1**.

**96. Bind replayed thinking to a prefix digest.** Extends #2.
- Harness: each response stores a SHA-256 chain digest of the request
  prefix (system, tools, earlier messages). A later request replays a
  signed thinking block only if the rebuilt prefix has the same digest.
  Old state without a digest counts as stale. A seed string versions the
  digest. `packages/llm/llm-pi-ai/src/prefix-binding.ts`, `1e0ca162d9`.
- Why: after our compaction or tool-result pruning (#8), a replayed
  signature can make the provider reject the whole request. That costs a
  failed request plus a retry.
- Where: API (Anthropic-compatible routes) or C if the client keeps the
  blocks. Effort S. Priority P2.

**97. Summarize on the model that last answered.** Extends #17.
- Harness: a small projection records provider and model of the latest
  assistant message. `/compact`, pressure compaction and overflow recovery
  all use that model. A newly selected model is used only after it has
  answered once. `packages/compaction/compaction-basic/src/answered-route.ts`,
  `ff825c2c7b`.
- Why: the old model holds the warm cache for the history. Summarizing
  there is a cache hit. Summarizing on the new model pays the full prefix.
- Where: C + AG. Effort S. Priority P2.

**98. Wrap injected context in `<system-reminder>`.** Extends #6.
- Harness: time and runtime-context messages are framed as
  `<system-reminder>...</system-reminder>`. The raw text stays in
  `source.sections` for the UI. The first snapshot "introduces"; later
  snapshots "replace". Existing logs are not rewritten.
  `packages/context/time-context/src/index.ts`, `085b5cbe11`,
  `docs/upgrade-guide/v0.2.2-rc.1/runtime-context-reminders/guide.md`.
- Why: the model stops treating injected context as the user's words. The
  frame is stable text, so it does not hurt the cache.
- Where: C (date/time injection), AG (time and memory injection). Effort S.
  Priority P2.

**99. Send the user's time zone with each prompt.**
- Harness: each prompt carries `timeZone`; else the process zone is used.
  An invalid zone fails the request.
  `docs/upgrade-guide/v0.2.2-rc.5/sdk-prompt-time-zone/guide.md`.
- Why: the Agents host runs on the user's PC or a cloud box, often in UTC.
  The phone knows the real zone. Without it, "tomorrow at 9" is wrong.
- Where: C sends the zone; AG uses it in the time reminder. Effort S.
  Priority P2.

**100. Action cards from a fenced block, not a tool.**
- Harness: the model ends its final answer with one fenced `action-card`
  block (`action`, `title`, `brief`, `details`). The Host reads it from the
  logged answer. The block is hidden; the card shows below the answer. Only
  the first valid block per turn counts. Earlier cards stay usable in later
  turns. `packages/interaction/action-cards`, `5935214e93`,
  `docs/upgrade-guide/v0.2.2-rc.5/independent-action-cards/guide.md`.
- Why: a tool costs a definition in every request and one more round trip.
  We already use tags (`<chart>`, `<map>`, `openui-lang`). Use the same
  pattern for follow-up suggestions and "do this next" buttons in Agents.
- Where: C (renderer), AG (prompt). Effort S. Priority P2.

**101. Image byte budget: hard cap plus target.**
- Harness: two numbers per image. `imageTargetBytes` is the wish (2 MiB);
  `maxImageBytes` is the hard cap. The encoder tries quality 85, 75, 60,
  then smaller dimensions, always from the source. The per-image cap is a
  share of the request budget (20 shares, 0.75 MiB each by default).
  `docs/upgrade-guide/v0.2.2-rc.5/pi-image-resize-defaults/guide.md`,
  `139c84202d`.
- Why: smaller uploads on mobile data, fewer image tokens, and no request
  failure when a user attaches many photos.
- Where: C (before upload). Effort S. Priority P2.

**102. Files upload: short timeout, then inline fallback with backoff.**
  Extends #12.
- Harness: upload timeout 20 s (was 60 s). After a timeout, the next
  request sends images inline. Each further timeout doubles the number of
  skipped requests. A success resets it. Up to 3 parallel uploads, 2
  retries after HTTP 429 with 500 ms delay. `packages/llm/llm-deepseek/src/file-store.ts`,
  `7d690b9689`, `d5974a9eda`.
- Why: a slow Files API must not hold the chat for a minute. The user on a
  phone sees an answer instead of a spinner.
- Where: API. Effort S. Priority P2.

**103. Mark subagent requests with session type and parent id.** Extends #16.
- Harness: requests carry `x-dsh-session-type` and
  `x-dsh-subagent-parent-session-id`. Route credentials are added last, so
  a plugin header cannot replace the auth token. `93d9ded727`.
- Why: we can split token cost per Agents task tree and per subagent in
  PostHog (`api_server/analytics.py`). It also shows which subagents waste
  cache.
- Where: AG sends, API logs and strips. Effort S. Priority P3.

**104. Bill tokens on a refusal.**
- Harness: a `refusal` stop gives `CONTENT_REFUSED` with the provider's
  explanation. The adapter yields the usage chunk first, then fails.
  `packages/llm/llm-deepseek/src/translate.ts`.
- Why: tokens before a refusal are billed by the provider. If we drop
  them, our usage accounting is low. The user also gets a clear message.
- Where: API (usage), C (message). Effort S. Priority P3.

**105. Programmatic tool calling (`run_code`) for Agents.** Not in the old
  list.
- Harness: the model writes one TypeScript program that calls tools as
  async functions. Only `run_code` is a provider tool. Default mode keeps a
  scoped REPL per agent, so variables survive between calls. Total tool
  calls per program are limited by the timeout budget. Output over the
  limit is dropped, but the program continues (`outputTruncated: true`).
  A timeout asks for a cooperative stop and keeps variables.
  `inspect(value)` shows a tool result as the model would see it.
  `packages/core/tool-registry-ptc`, `packages/ptc-runtime/ptc-runtime-node`,
  `fd5037037a`, `327d5de8d6`, `b0dd2f044e`,
  `.agents/notes/implemented/architecture/2026-11-09-retained-ptc-scoped-repl.md`.
- Why: ten tool calls in one program are one model round trip, not ten.
  Big intermediate results stay in the program, not in the context. That
  is a large cut in tokens for mail sorting, file work and web research.
- Where: AG (`agents/executor` sandbox has Python; a Python REPL with the
  same rules is enough). Effort L. Priority P2.

### 3.2 Stability on bad mobile networks

**106. Prompt idempotency by client request id.**
- Harness: each prompt carries a request id. The controller remembers the
  ids of the first inserted messages per Session, reading only new log
  entries. A retry with a known id returns `accepted: true` at once. It
  checks again after the async attachment upload and in the error path, so
  two parallel retries admit only one input. Inherited (forked) messages do
  not count. `packages/api/session-controller/src/commands.ts`
  (`hasPromptRequest`), `f1b3487a51`.
- Why: on a flaky network the phone does not know if a send arrived. Our
  host (`agents/host/src/chuk_agents_host/serve.py`) makes its own
  `task-N` ids, so a resend can start the task twice. The chat outbox
  (`lib/features/agents/storage/agents_task_outbox.dart`) needs the same guarantee
  from the far side.
- Where: AG host (accept a client id), C (send a stable id from the
  outbox), API (same for chat sends). Effort S-M. Priority **P1**.

**107. Give back claimed input when a step never started.**
- Harness: the inbox projection tracks queues *and* claims. Input leaves
  the queue before prompt assembly. If the user stops, a pre-step hook
  fails, or the process dies before `step/start`, the batch goes back to
  the head of the queue. On resume, an interrupted claim is restored. A
  fork never inherits a claim. Producers that own their own retry (goal
  rounds, ACP prompts, schedules) withdraw their returned input.
  `packages/core/agent-loop/src/inbox.ts`,
  `.agents/notes/implemented/architecture/2026-11-24-inbox-returns-claims-for-an-unopened-step.md`,
  `da3ba0f245`.
- Why: their bug reports match ours: "Stop during compaction lost my
  prompt"; subagent results and schedule reminders vanished after a crash.
  On the Agents host a phone message must never vanish.
- Where: AG (runtime loop and manager). Effort M. Priority **P1**.

**108. "Continue generating" after a transient failure.**
- Harness: when a turn ends with `RATE_LIMIT`, `SERVER`, `TIMEOUT`,
  `TRANSPORT`, `EMPTY_RESPONSE`, `STREAM_CLOSED` or
  `INVALID_TOOL_ARGUMENTS`, and real user input was admitted, the composer
  shows a play button. It sends an *empty* message with
  `source.kind: 'retry'`. No artificial "please continue" text enters the
  history. The failed turn stays closed. The button is hidden while a draft,
  attachment or queued input exists. Eligibility is a small projection
  (`conversationContinuation`). `packages/api/session-controller/src/continuation.ts`,
  `packages/client/ui-conversation/src/client/input/hub.ts`, `2cee373847`,
  `.agents/notes/implemented/feature/2026-10-26-manual-generation-continuation.md`.
- Why: after a network drop the user wants the answer to go on, not to
  regenerate and lose tool work. The allowlist is separate from the auto
  retry policy, so it still works after retries are used up.
- Where: C (chat and Agents composer), AG (accept empty retry), API (chat
  path). Effort M. Priority **P1**.

**109. Reconnect MCP when the server forgets the session.**
- Harness: an HTTP 404, or HTTP 400 that names the session, on a
  Streamable HTTP server starts a reconnect (500 ms doubling to 30 s). The
  rejected call did not run, so it is sent once more on the new session.
  Calls still waiting when the link broke fail with
  `MCP_SERVER_UNAVAILABLE`. `packages/mcp/mcp-client/src/connection.ts`,
  `1973f61547`.
- Why: a phone app that returns from background often holds an MCP
  session that the server already dropped. Today that shows as a tool
  error.
- Where: C (`lib/features/connectors/mcp/`), AG. Effort S. Priority **P1**.

**110. Full failure-code table; retry `INVALID_TOOL_ARGUMENTS`.** Extends #18, #19.
- Harness: `LLM_FAILURE_CODES` lists all codes. Codes with
  `retryChoice: true` can be picked in a per-provider retry policy editor.
  Invalid tool-call JSON is now its own code and retried by default.
  `Retry-After` accepts seconds or an HTTP date.
  `packages/llm/llm/src/error.ts`, `retry-policy.ts`,
  `packages/llm/llm-deepseek/src/transport.ts`, `1cb8a494dc`, `7be4511492`.
- Why: weaker models (GLM Flash, DeepSeek Flash) sometimes emit broken
  tool JSON. One fresh sample fixes it, at the cost of one request. Today
  we show an error.
- Where: API + C + AG. Effort S. Priority P2.

**111. Pairing that survives lost responses.**
- Harness: the new browser makes an id and a random secret *before* the
  first request. Create, status and cancel are idempotent with these
  credentials. A lost "approved" response can be fetched again and returns
  the same cookie, without a longer lifetime. First approve or deny wins.
  Retries: exponential, start at the poll interval (2 s), cap 10 s, max 3
  extra attempts, per-attempt timeout 10 s. Request lifetime 5 min, pool of
  32, one new request per second. An unknown cancel keeps the credentials
  and blocks a second request. `packages/client/remote-connection/README.md`
  ("Pairing requests"), `src/pairing-requests.ts`, `a4df6e5dbc`.
- Why: our pairing restore (`lib/features/agents/pairing/agents_pairing_restore.dart`)
  and any approval round trip run over the relay from a phone. The
  "client-made id + secret, then poll" shape removes double requests and
  lost approvals.
- Where: C + API relay (`routers/cowork/`) + AG host. Effort M. Priority P2.

**112. Classify web-fetch transport failures.**
- Harness: walks the error cause chain and maps system or undici codes
  (certificate errors, DNS, reset, timeout) to stable codes and a short
  model summary. The UI shows a readable cause.
  `packages/web/web-fetch-http/src/transport-failure.ts`, `2ec306eacb`.
- Why: the model can decide "retry later" versus "site is broken" instead
  of looping (#23). The user sees why.
- Where: AG (fetch tool), API (server-side fetch). Effort S. Priority P3.

**113. Rebuild the chat window after a failed incremental update.**
- Harness: if an incremental flush of the conversation view fails, the
  view rebuilds the whole window and keeps the first error for the report.
  `d27dc27538`. Related: "preload earlier history with explicit consumption
  intent" (`336084d461`) loads older pages only when the user scrolls there.
- Why: after reconnects our message list can hold a gap or a duplicate. A
  full rebuild as fallback is cheaper than a wrong screen.
- Where: C (`chat_ui_*`, Agents transcript). Effort S. Priority P3.

**114. Keep the draft safe; recall sent drafts.**
- Harness: draft attachments stay when the user switches Sessions
  (`ba7563301c`). ArrowUp/ArrowDown recall earlier sent texts
  (`69ebdc8446`). The draft clears only after the Host accepts the input
  (already #67).
- Why: on mobile the user switches chats while an upload runs. Losing a
  photo draft is a common complaint.
- Where: C. Effort S. Priority P3.

**115. Archive idle sessions; store events compressed.**
- Harness: SQLite store with one row per event, payloads in compressed
  frames, and a cold pass that packs Sessions idle for 30 days into one
  Zstandard level-12 frame. Any open restores them.
  `packages/session/session-persistence-sqlite/src/cold.ts`, `9d2a72ff0f`.
- Why: the Agents host runs for months on the user's PC and on cloud
  boxes. Session logs grow. Our chat cache (`chat_cache.db`) has the same
  shape.
- Where: AG (host session store), maybe C cache. Effort M. Priority P3.

**116. Say why an agent is gone.**
- Harness: a request to a disposed agent states the reason: runtime
  shutdown (with the last process event), server shutdown, or loop unload
  (time and plugin). `packages/sdk/server/src/process-events.ts`,
  `0750436cb4`.
- Why: "agent not found" after a host restart confuses the phone user. A
  reason lets the app offer "Resume" instead of an error.
- Where: AG host, C message. Effort S. Priority P3.

### 3.3 Agents UX

**117. One status table per session: running, waiting for you, unread.**
  Extends #72.
- Harness: the Host keeps one read record per Session in memory. It
  derives the latest finished turn and a failure flag from `turn/end`. All
  connected clients share marks. A completion that happens while every
  client is offline still shows as unread. The read position only moves
  forward. Auto-read happens only when a visible, focused main view has
  rendered the finished turn. Manual "mark unread" survives auto-read.
  `packages/client/ui-session-status/README.md`,
  `.agents/notes/implemented/feature/2026-10-23-session-reading-memory.md`,
  `a39d44b5dc`.
- Why: our users run Agents on phone and desktop at once. Today a task
  that finished overnight does not stand out on either device.
- Where: AG host (records), C (inbox list). Effort M. Priority **P1**.

**118. Session panel.**
- Harness: a header toggle opens a panel with facts about the current
  Session: working folder, change requests, jobs, subagents. It docks
  beside the transcript when there is room, otherwise it floats. Sections
  come from plugins and can be reordered. `packages/client/ui-session-panel`,
  `eaf815665a`, `251e3300a4`.
- Why: on the phone the transcript hides running jobs and subagents. A
  bottom sheet with the same sections gives a status view.
- Where: C. Effort M. Priority P2.

**119. Timeline: task tree with weighted progress and timed reports.**
- Harness: the agent keeps a task tree (replaces todo). Progress uses
  weights per sibling (done weight 3 + open weight 1 = 75%). Subagents
  report progress and blockers into the shared tree. After 24 iterations
  without a task update, the agent gets a reminder. Background reports at
  15 min, 1 h and 4 h; each level merges the level below. Each task and
  report has a discussion thread. Export/import as `.timeline.json`.
  `packages/experimental/timeline/README.md`, `d997173e45`, `1e2827d151`.
- Why: long Agents jobs on a phone need "what happened in the last hour"
  more than a full transcript. The hourly report is also a good push
  notification body.
- Where: AG (tree, reports), C (progress strip, report list). Effort L.
  Priority P2.

**120. Todo stale-list reminder.** Extends #51.
- Harness: if a todo list with open items has not changed for 64 assistant
  messages, inject a `<system-reminder>` with the list (max 16,384 chars,
  excerpt centred on the first open item) and the rule "reconcile, or clear
  with `todos: []`". `packages/todo/tool-todo/src/reminder.ts`, `88e9fa20cd`.
- Why: the phone shows the plan. A stale plan says "step 2 running" for an
  hour. Cheap fix.
- Where: AG. Effort S. Priority P2.

**121. Side conversation (`/side`).**
- Harness: `/side` forks the Session at the latest finished turn and opens
  the child in a side tab. The child has `origin: 'side'` and is hidden
  from the main list. `packages/experimental/client-ui-sidechat`,
  `584a962898`, `.agents/notes/implemented/architecture/2026-11-26-side-conversation-source.md`.
- Why: the user can ask "what does this error mean?" without derailing a
  running Agents task. The fork shares the prefix, so the first side
  request is a cache hit.
- Where: C + AG. Effort M. Priority P2.

**122. Send a message to another session.**
- Harness: `session_send_message` (off by default). A running recipient
  reads it at its next input boundary; an idle one starts a turn; an
  inactive one resumes first. The recipient sees the sender Session. The
  tool never waits for a reply. Subagents are not valid targets.
  `packages/session/tool-session-control/README.md`,
  `docs/user/session-control.md`, `bd77229a9c`.
- Why: "when the build agent finishes, tell the deploy agent" without the
  user as a relay.
- Where: AG. Effort M. Priority P3.

**123. Read-only session and workspace list tools.**
- Harness: tools that list Workspaces and Sessions (titles, state), with
  no write access. `packages/session-query/tool-session-list`, `b94bebc75d`.
- Why: the personal agent can answer "what did I run yesterday?" and find
  a Session id for #122.
- Where: AG. Effort S. Priority P3.

**124. Subagent capacity in `list_agents`; no interrupt tool by default.**
- Harness: `list_agents` returns `{ running, limit, agents }` with a
  capacity line first; the limit is shared over the whole tree.
  `interrupt_agent` is off in all built-in presets.
  `docs/upgrade-guide/v0.2.2-rc.5/list-agents-capacity/guide.md`,
  `docs/upgrade-guide/v0.2.2-rc.1/subagent-interrupt-default/guide.md`.
- Why: the model stops spawning into a full pool and stops killing its
  own children by mistake. The phone can show "3 of 4 helpers busy".
- Where: AG, C (status). Effort S. Priority P2.

**125. Default subagent model, read at each call.**
- Harness: one setting picks the default model for subagents. The tool
  reads it at each call, so a change applies without restart.
  `315d12af70`, `10a0b26af2`.
- Why: the user can set "helpers use the cheap Flash model" from the phone.
  Direct cost cut.
- Where: AG + C setting. Effort S. Priority P2.

**126. Fewer approval prompts: weaker sandbox request is a no-op.** Extends #28.
- Harness: if the model asks for `sandbox_permissions` that are weaker
  than the current ones, the call runs without an approval.
  `packages/sandbox/sandbox/src/escalation.ts`, `dad92aacba`. Related: a
  linked worktree's `.git` dir is granted automatically
  (`e995f24c38`).
- Why: every approval is a push and a wait on the phone. Remove the ones
  that grant nothing.
- Where: AG. Effort S. Priority P2.

**127. Change permissions when a session resumes.**
- Harness: the SDK accepts permission overrides on resume (`e198ef07b3`).
- Why: "continue this task, but now auto-approve file edits" from the
  phone, without a new Session.
- Where: AG + C. Effort S. Priority P3.

**128. Show injected context and compaction as rows.**
- Harness: context injections show as tool-call-like rows in the process
  area (`917aab8204`). A compaction row opens the summary in the sidebar
  (`f868dc2718`). Retry and delivery rows align with tool rows
  (`08f71eb52a`). While a running step group thinks, finished work stays
  visible (`f64af1654d`).
- Why: the user sees why the agent "remembered" something and what the
  summary kept. It explains cost jumps too.
- Where: C. Effort S. Priority P3.

**129. IM host: persist before acknowledge, deduplicate deliveries.**
- Harness: intake resolves only after the message record *and* an event
  deduplication digest are stored; then the adapter acknowledges the
  platform. Each delivery is a stored intent (`steer`, `followup`,
  `inject`) deduplicated against the Session log. `/stop`, `/clear`,
  `/new`, `/status`, `/help` run before routing. Default output is `none`:
  the agent publishes only with `im_send` / `im_reply`.
  `packages/experimental/im`, `.agents/notes/implemented/architecture/2026-10-25-im-architecture-v4.md`,
  `75f08dba22`.
- Why: our Agents Telegram bridge gets webhook redelivery on slow links.
  The same message must not start two tasks.
- Where: AG. Effort M. Priority P2.

**130. Import chats from another app's export.**
- Harness: upload a DeepSeek chat export ZIP; the Host imports the newest
  conversations one by one as Sessions and streams progress.
  `packages/experimental/deepseek-chat-import`, `.agents/notes/implemented/feature/2026-11-11-deepseek-chat-export-import.md`.
- Why: lowers switching cost for new users (ChatGPT, DeepSeek, Claude
  exports). Imported chats go through our normal E2E encryption.
- Where: C (picker, progress) + API or C (parser). Effort M. Priority P3.

### 3.4 Smaller notes (no new item)

- #50 (changed files per turn): their git timeout fell from 30 s to 3 s.
  On timeout the turn shows no card. Use 3 s if we build #50.
- #25 (parallel tools): read-only tools are now marked concurrency-safe by
  default (`2c37d513ed`).
- #23 (repeat reminder): nested calls inside a program do not count; waits
  and job reads end the chain (`restartCountAfter`).
- #33 (`apply_patch`): now on wherever `edit` is on.
- #31 (auto review), #41 (goal): no material change seen.
- CI hygiene (for #81 to #91): they now reject silent empty `catch`
  blocks, costly unkeyed CSS selectors, and whitespace errors in each PR
  diff; stale PRs close after 21 days.

## 4. For other threads (do not build here)

These items belong to other people's areas. Listed for hand-over only.

### 4.1 Hosted VPS / cloud sandbox boxes

- **Remote execution environment.** `packages/experimental/environment`,
  `environment-ssh`, `environment-ssh-config`, `environment-local`. A tool
  sends the source of one self-contained function to a small daemon
  (`daemon.js serve --stdio`, Node only, no plugins). The daemon runs it in
  a fresh `node:vm` context with `fs`, `path` and a shell-free `exec`.
  Results are formatted on the origin. Each new connection starts a fresh
  process; a live connection reuses it. Unknown SSH host keys need a pinned
  fingerprint or a human confirmation; changed keys fail. Notes:
  `.agents/notes/implemented/architecture/2026-11-04-environment.md`,
  `2026-11-23-environment-transport-process-ownership.md`,
  `2026-11-26-environment-runner-selects-handle.md`.
- **Computer Use over MCP.** `packages/experimental/cua-mcp` serves the
  Computer Use tools to any MCP client (`300f3f3498`); Windows provider in
  `cua-windows`. Per-app grants across Sessions (`e8905b269b`). Held keys
  and mouse buttons are reported and released on stop or error
  (`9c584d1e0b`).
- **Agent and human acting at the same time.** Experimental conflict
  handling for agent-agent and agent-human input on the same desktop
  (`cc8dd8ea2d`, `docs/persistence-changes/2026-11-18-cua-activity-context.md`).
- **Liveshare owner claim.** One process owns the relay registrations;
  claim without expiry; a stale record of a dead process is reclaimed
  (`.agents/notes/implemented/feature/2026-11-11-liveshare-owner-state-host-claim.md`).

### 4.2 Typst / document rendering

- **`document_render`, `document_convert`, `document_recalculate`.**
  `packages/document/tool-document`, backend `packages/document/office-kit`.
  `document_render` returns pages, slides or sheet ranges as PNG in the
  tool result, with page, `dpi` and `renderer` arguments. Images are stored
  in the attachment store before the result is logged, so resume and fork
  keep them and image offload (#10) applies. Convert and recalculate never
  write the workspace; outputs go to an owner-only temp dir. The three
  tools are registered only after the `office` skill loads, so they cost
  nothing otherwise. Notes: `2026-10-31-native-office-tool.md`,
  `2026-11-06-single-office-skill.md`.
- **Poppler for PDF.** `renderer: poppler` runs `pdftoppm` as a
  short-lived subprocess; the PDF goes in on stdin, PNGs come out on
  stdout, no temp files (`2026-11-23-poppler-pdf-renderer.md`,
  `fe0255f72f`). Good model for rendering Typst output to images for
  self-check.
- Bundled Python has `pypdf` with usage hints (`4e1db9ca15`).

### 4.3 HTML/JS artifacts in WebView

- **Script realms.** `packages/client/script-realm` and
  `script-realm-iframe`: a package that opts in gets its own `iframe`
  realm, created per package by a factory; others stay in the main realm
  (`2fc9df3000`). Realm-independent JSON and DOM checks were needed after
  the split (`64ac8d1a5b`, `7b4340ecd9`).
- **Dynamic client bundles.** Packages load as dynamic plugins; dependency
  stylesheets and fonts are published as package assets
  (`da0bb41b49`, `28dfa06cca`). Useful if artifacts ever load shared
  libraries from our own origin.
- **Markdown fence dispatch.** Fences are rendered by language through a
  keyed slot (`a98f470d75`), so a new renderer (for example an artifact
  fence) is one registration.
- **Markdown parser upgrade** removed quadratic table and list parsing
  (`b35eaa2f64`). Check our parser for the same issue in long answers.

### 4.4 Voice mode with tools

- **Read-aloud by segments.** The Host cuts the reply into about 30 s
  segments and synthesizes one per request. The client asks for the next
  segment only when the unplayed audio falls below `dispatchBelowSeconds`.
  Stop cancels the request in flight, so an early stop costs only what was
  played. The Host converts Markdown to speech text itself, so a code-only
  segment is never sent. A failed segment can resume without paying again
  (`packages/experimental/read-aloud`,
  `.agents/notes/implemented/feature/2026-11-23-read-aloud-segment-pacing.md`).
- **Cloud speech recognition with auto order.** `speech-to-text-deepseek`
  sends the full WAV to `/v1/tools/asr` (no streaming). `defaultProvider:
  auto` with `autoOrder: [deepseek-asr, sensevoice-local]`. The provider is
  chosen *before* recording; a failed recognition never re-routes audio
  (`docs/upgrade-guide/v0.2.3-alpha.2/voice-input-cloud-default/guide.md`,
  `.agents/notes/implemented/feature/2026-11-04-deepseek-cloud-speech-recognition.md`).

## 5. Start here

If time allows only five items: 106 (idempotent prompts), 107 (give back
claimed input), 108 (Continue generating), 95 (MCP tools on demand), 93
(section-based system updates). Then 109, 117, 97, 125, 101.
