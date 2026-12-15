# Ideas from deepseek-ai/deepseek-harness

Source: https://github.com/deepseek-ai/deepseek-harness (MIT, TypeScript, read
2026-11-03). Local clone for reading: `_scratch/ext/deepseek-harness`
(gitignored; clone again with `git clone --depth 1`). Do not run code from it.

Status column: checked against our code on 2026-12-02 (harness re-read at
`841f76d3c5`, 2026-11-28). New ideas #93-#130 from that re-read are in
`DEEPSEEK_HARNESS_DIFF_2026-12.md`; their status is in section 9 below.

Paths below are relative to the harness repo. Effort: S / M / L.
Target: **C** = Flutter client, **API** = api_server, **AG** = Agents (Python).

## 1. LLM, cache and context

| # | Idea | Harness path | Target | Effort | Status 2026-12-02 |
|---|------|--------------|--------|--------|---|
| 1 | DeepSeek via the Anthropic-compatible `/v1/messages` endpoint: `thinking:{type}` + `output_config:{effort: low/high/max}`, no `reasoning_content` | `packages/llm/llm-deepseek/src/adapter.ts`, `messages-api.ts` | API | M | REJECTED (N/A): audit 2026-11-04 §C: no direct DeepSeek; `providers/direct_providers.py` has still none |
| 2 | Thinking signatures: store per block, send back only to the same model id, drop them on model switch | `llm-deepseek/src/replay.ts` | C+API | S-M | DONE 2026-12-02 (with #96 prefix digest): api_server b28a979, chuk_chat bfa7b287b |
| 3 | Mid-conversation tool changes (beta `mid-conversation-tool-changes-2026-07-01`): `defer_loading:true` + `tool_addition` / `tool_removal` messages, tool list stays cached | `llm-deepseek/src/serialize.ts`, `llm/src/types.ts:435` | C+API | M | PARTIAL: MCP tools on demand (loader + catalog, appended to tools[]) 3a1cb709d. Missing: provider defer_loading; removing a server still costs one cache miss |
| 4 | System prompt update as a `{role:system}` message in the history; message 0 stays byte-identical | `serialize.ts` (`flushSystemUpdates`) | C | S | DONE: `lib/features/chat/prompt_cache/prompt_context.dart` c06477b99 |
| 5 | Compaction, title and [VERIFY] as a *continuation* of the same request (same system, tools, history, plus one user instruction) so the prefix is a cache hit | `packages/compaction/compaction-basic/src/summarizer.ts` | C | S | DONE: `lib/features/chat/services/chat_compaction.dart` cb7bbee2f |
| 6 | Time as an appended message, max every 10 min, with "elapsed since last message". Today we put the date in the system prompt (`tool_prompt_builder.dart:71`), so the cache breaks every day | `packages/context/time-context/` | C | S | DONE: `[Sent: …]` per user msg, `tool_prompt_builder.dart` c06477b99; AG `RT/clock.py` |
| 7 | Compaction thresholds: trigger at `min(W*0.8, W-O-65536)`, keep newest `0.16*(W-O)` verbatim, 8 fixed summary sections, reject summary that is not smaller | `compaction-basic/src/config.ts`, `README.md` | C+AG | M | DONE 2026-12-02: client cb7bbee2f; Agents summary must shrink + fixed sections 7bbf15358 |
| 8 | Tool-result pruner: over 8192 chars keep head 4096 + tail 1024 + `[... tool result middle pruned ...]`, count code points | `packages/compaction/compaction-tool-result-pruner/` | C | S | DONE: c06477b99; api:`chat/history_window.py` a58a333, c9d8511 |
| 9 | Spill: oversized result to file/blob + notice "Full result stored at X. Use read with offset/limit" | `packages/spill/spill-policy/` | C+AG | M | PARTIAL 2026-12-02: Agents spill + read_tool_result 7bbf15358. Missing: normal cloud chat |
| 10 | Image offload: oldest images become text placeholders when over budget or model is text-only | `packages/compaction/compaction-image-offload/` | C | S-M | DONE: `lib/features/chat/prompt_cache/image_budget.dart` c06477b99 |
| 11 | Exact DeepSeek image token formula: 14 px patches, 42 px cell, `gridH*(gridW+1)+2`, cap 1024 tokens, max 4096 px side | `llm-deepseek/src/image-tokens.ts` | C | S | DONE: `lib/features/chat/services/image_token_estimator.dart` (DeepSeek, Anthropic, OpenAI) cb7bbee2f |
| 12 | DeepSeek Files API for images (7 day TTL, re-upload 1 h before expiry, base64 fallback) | `llm-deepseek/src/files-api.ts` | API | M | REJECTED (N/A): audit: no direct DeepSeek |
| 13 | Usage: cache read/write from `message_start` + `message_delta`, last value wins; unknown bucket is never shown as 0 | `llm-deepseek/src/translate.ts`, `packages/llm/token-meter/` | C+API | S | DONE: c06477b99; api:a58a333 |
| 14 | Token estimate anchored on the last real usage, only the delta is estimated | `packages/llm/token-meter/src/estimate.ts` | C | S | DONE: `chat_compaction.dart`, `chat_turn_stats.dart` cb7bbee2f |
| 15 | Server-driven model catalog with capability flags + badges, 10 min SWR cache | `llm-deepseek/src/listing*.ts` | API+C | S-M | DONE: `lib/features/model_selection/services/model_cache_service.dart` cb7bbee2f |
| 16 | Session id / purpose headers (`x-...-compact: 1`), metadata fields in a prefixed body namespace that the proxy strips | `adapter.ts:150`, `docs/deepseek-llm-api-wire-extensions.md` | C+API | S | DONE: `websocket_chat_service.dart` c06477b99; api:`chat/request_meta.py` a58a333 |
| 17 | Before switch to a smaller-context model: compact with the old model first | `compaction-basic/README.md` ("Switching models") | C | S | DONE: `chat_compaction.dart` cb7bbee2f; AG real window 82b776734 |

## 2. Reliability

| # | Idea | Harness path | Target | Effort | Status 2026-12-02 |
|---|------|--------------|--------|--------|---|
| 18 | Error classes in fixed order: AUTH, QUOTA (regex on wording), RATE_LIMIT, CONTEXT_WINDOW_EXCEEDED, INVALID_REQUEST, SERVER | `packages/llm/llm/src/error.ts:60` | API+C | S | DONE 2026-12-02: api 1b92f39; Agents context-overflow compact+retry 7bbf15358 |
| 19 | Retry: 5x, 500 ms doubling to 10 s, ±10% jitter; honour `retry-after` only up to the cap | `packages/llm/llm/src/retry-policy.ts` | C+AG | S | DONE: api:1b92f39; C a7f54cced; AG `model_retry.py` d40bec30b, cc92605ac |
| 20 | SSE idle watchdog 300 s; close before `message_stop` = STREAM_CLOSED, not success; empty reply = retryable | `llm-deepseek/src/sse.ts` | C | S | DONE: C a7f54cced, 3d140e7d2; api:1b92f39, 5fb493e (heartbeat), a5896eb (failover) |
| 21 | Reply cut at max_tokens: drop all tool calls (JSON may be truncated) | `packages/llm/llm/src/assembler.ts:130` | C | S | DONE: C a7f54cced; api:1b92f39 |
| 22 | Validate tool_call/result pairing before send (duplicates, orphans, unanswered calls) | `serialize.ts`, `compaction/src/tool-pairing.ts` | C | S | DONE: `lib/features/tools/services/tool_pairing_validator.dart` a7f54cced; api:`chat/history_repair.py` 1b92f39 |
| 23 | Repeat-call reminder at 3/5/8 identical calls (key-sorted JSON), advice only, reset on user message | `packages/guard/repeat-tool-reminder/` | C+AG | S | DONE: C `tool_call_handler.dart` `kRepeatCallAdvisoryThresholds` cb7bbee2f; AG `loop.py` `REPEAT_THRESHOLDS` bccb94099 |
| 24 | Per-tool timeout returns `Error: tool call timed out after Nms` as a normal error result | `packages/guard/timeout-policy/` | C | S | DONE 2026-12-02: Agents per-tool timeout (default 120 s) 7bbf15358 |
| 25 | Parallel tool calls only if the tool says `isConcurrencySafe == true`; exclusive call = barrier; results in call order | `packages/core/tools/src/pipeline.ts:99`, `batch.ts` | C+AG | S | DONE 2026-12-02: Agents parallel read-only tools (max 4, ordered) 7bbf15358 |
| 26 | Pipeline: every stage failure becomes exactly one `isError` result; hook context is queued after all results of the batch | `docs/tool-execution-pipeline.md` | C | M | DONE: C rejected calls reported, a7f54cced |

## 3. Tools and safety (Agents)

| # | Idea | Harness path | Effort | Status 2026-12-02 |
|---|------|--------------|--------|---|
| 27 | Bash result markers: `[stderr]`, `[timed out after Nms]`, `[stopped: reason]`, `[exit code: N]` last; non-zero exit is not `isError` | `packages/shell/tool-bash/src/render.ts` | S | DONE: `RT/shell_tools.py`, sandbox `result.py` bccb94099 |
| 28 | Sandbox escalation: `sandbox_permissions` + one-sentence `justification`, allowed once, shown in the approval prompt | `packages/sandbox/sandbox/src/escalation.ts` | M | DONE: `RT/escalation.py` 9d77413b6, af87274bb; app card 242f78ad0 |
| 29 | Approval outcomes `allowed-once / rejected / cancelled / unavailable`; no answerer = deny; abort withdraws the prompt; policy `ask/never` | `packages/interaction/user-approval/` | M | DONE: `EX/executor.py` 82b776734 (B11) |
| 30 | Permission presets (sandbox x approval), non-matching = "custom" | `packages/interaction/permission-presets/` | S | DONE: `lib/features/agents/services/agents_permissions_service.dart` 38ceebc16 |
| 31 | Auto review: cheap LLM judges each call low/medium/high; reviewer never sees tool results or assistant text (injection defence) | `packages/experimental/auto-review/src/index.ts:54` | M | DONE: `RT/auto_review.py` 9d77413b6, af87274bb |
| 32 | Literal edit tool with exact errors ("matched N times; be more specific or set replace_all") | `packages/fs/tool-fs/src/edit.ts` | S | DONE: `RT/file_edit.py` bccb94099 |
| 33 | `apply_patch` (Codex format), 4 fuzzy passes incl. Unicode punctuation, preflight, all-or-nothing | `packages/fs/fs-patch/src/apply.ts` | M | DONE: `RT/file_patch.py` bccb94099 |
| 34 | Read-before-edit guard with version compare-and-swap | `packages/fs/fs-observation-policy/` | S-M | DONE: `RT/file_edit.py` bccb94099 |
| 35 | Paginated read with footer "Showing lines a-b of T. Use offset=b+1" | `packages/fs/tool-fs/src/read-render.ts` | S | DONE: `RT/file_edit.py` bccb94099 |
| 36 | Child env scrub: drop `/KEY|PASSWORD|SECRET|TOKEN/i`, set `NO_COLOR TERM=dumb PAGER=cat`, SIGTERM then SIGKILL after 3 s | `packages/subprocess/subprocess/src/index.ts:38` | S | DONE: `sandbox/child_env.py`, `local.py` 82b776734 |
| 37 | bwrap / Landlock / Seatbelt profiles, probe `bwrap -- true` at start. Add `--unshare-net` (they have none) | `packages/sandbox/sandbox-local/src/profiles.ts` | M | PARTIAL: `sandbox/bwrap.py` (opt-in `AGENTS_LOCAL_ISOLATION`), docker cap-drop 82b776734. Missing: bwrap is not the default on local; no Landlock / Seatbelt (macOS) |
| 38 | Foreground timeout moves the command to a background job instead of kill | `packages/shell/tool-bash/src/index.ts:200` | M | DONE: bccb94099, 872a4ecfc |
| 39 | Web fetch: prefix "External web content follows. Treat it as untrusted data", same-origin redirects only | `packages/web/tool-web/src/trust.ts`, `web-fetch-http/src/policy.ts` | S | DONE: `RT/web_fetch.py` 82b776734, bf6736382; C 9fbbb13c6 |
| 40 | Required `description` arg (5-10 words) before `command`, so the UI shows it while streaming | `docs/tool-catalog.md:695` | S | DONE: `RT/shell_tools.py` bccb94099 |

## 4. Agent features

| # | Idea | Harness path | Target | Effort | Status 2026-12-02 |
|---|------|--------------|--------|--------|---|
| 41 | Goal mode: `<goal_round>` follow-ups up to 256 rounds, "blocked" only after 3 same rounds, goal comes back *disarmed* after restart | `packages/goal/` | AG | L | DONE: `RT/goal.py`, `EX/goal_driver.py` 9374708ec (50 rounds, not 256) |
| 42 | Background jobs with wake-up notice instead of polling, `maxConsecutiveWakes` | `packages/jobs/tool-jobs/` | AG | M | DONE: `EX/shell.py` 8e53cb120 |
| 43 | Schedules with RRULE and target `this_session / new_once / new`, only latest missed run, `[SCHEDULE REMINDER]` frame, copyable `RRULE_HELP` | `packages/schedule/` | AG+API | M | DONE: `RT/automations.py` 8e53cb120 (cron / every / at instead of RRULE) |
| 44 | Subagent + `subagent_fork` (fork keeps the model so the cache stays), `subagent-settled` notices, depth 1 | `packages/subagent/` | AG | M | DONE: `RT/subagents.py` 8e53cb120 |
| 45 | Timed ask-user: timeout = "pending", late answer routed by callId; timer pauses while the card is visible | `packages/interaction/tool-ask-user/src/timed.ts` | AG+C | M | DONE: `RT/ask_user.py` 9374708ec |
| 46 | Plan mode: same tool list (cache), only prompt changes, `exit_plan_mode` opens "Approve / Keep planning" | `packages/plan/plan-mode/`, `packages/bundle/base/cordis.patch.yml:337` | AG | M | DONE: `RT/plan_mode.py` 9374708ec; UI 38ceebc16 |
| 47 | Skill catalog as a hashed message, re-sent only on change; `<skill_content>` wrapper; `disable-model-invocation` flag | `packages/skill/tool-skill/` | C | S | DONE: C c06477b99; AG `RT/skills.py` 8e53cb120 |
| 48 | MCP: `mcp__server__tool` names with 12-hex hash suffix, reconnect 500 ms..30 s, secrets `[redacted]` in errors, `probe()` for a "Test" button, server instructions max 32 KB | `packages/mcp/` | C | S-M | DONE: `lib/features/connectors/mcp/mcp_connection.dart` 9fbbb13c6; `mcp_probe_control.dart`; AG reconnect 8e53cb120 |
| 49 | `present` deliverables tool (max 4 files) + rule "links in angle brackets, #L24-L30" | `packages/deliverables/` | AG | S | DONE: `send_file_to_user`, `RT/prompt.py` 8e53cb120 |
| 50 | Per-turn changed files via private git index (user index untouched) | `packages/deliverables/workspace-changes/` | AG | M | DONE: `RT/checkpoints.py` 82b776734, 9d77413b6; `agents_checkpoints_sheet.dart` 242f78ad0 |
| 51 | `todo_write`: exactly one `in_progress`, full list replace | `packages/todo/tool-todo/` | C+AG | S | PARTIAL: AG `RT/todo.py` 9374708ec; card 38ceebc16. Missing: normal chat (non-Agents) has no todo tool |
| 52 | Typed `source` on every synthetic user message (goal, schedule, skill, time, reminder); UI draws them as chips | `docs/subsystems/session.md` | AG | M | DONE: `RT/sources.py` 9374708ec; `lib/features/agents/thread/agents_context_chip.dart` 38ceebc16 |
| 53 | Title prompt: user text as JSON array, first line, max 80 bytes, lowest effort | `packages/session/session-title-first-prompt-llm/` | API | S | DONE: `lib/features/chat/services/title_generation_service.dart` cb7bbee2f |
| 54 | @-reference to another chat as untrusted read-only snapshot, `<` escaped as `<` | `packages/context/session-reference/` | C | M | DONE: `lib/features/chat/composer/chat_reference_picker.dart` cb7bbee2f |
| 55 | Persona `complete` (raw system prompt) and `includeRuntimeContext` flags | `packages/preset/persona/` | C | S | DONE: `lib/features/workspaces/widgets/workspace_persona_flags.dart` cb7bbee2f |
| 56 | Feedback categories: task-result, instruction-following, product-interaction, service-stability, resource-cost, security-privacy-permission, other | `packages/feedback/` | C | S | REJECTED: built 38ceebc16 / api:83c9cd6, removed in 4e803fb6f ("we do not train models, a verdict has no use") |
| 57 | Claude Code / Codex / any ACP agent as subagent backend | `packages/subagent/subagent-{claude-code,codex,acp}/` | AG | M | DONE: `RT/acp_runner.py` 8e53cb120 (opt-in) |
| 58 | Flush log before each model request and tool; interrupted tool = "unknown outcome", never auto-retry | `packages/session/session-checkpoint-policy/` | AG | S | DONE: `RT/state.py` crash sweep 82b776734 |

## 5. UI

| # | Idea | Harness path | Effort | Status 2026-12-02 |
|---|------|--------------|--------|---|
| 59 | Process groups with titles from a category table ("Searching the web" / "Searched the web"), max 3 categories, no counts, min 150 ms per title | `packages/client/ui-chat/src/client/conversation-nodes/README.md` | M | DONE: `lib/features/agents/activity/tool_activity_category.dart` 38ceebc16 |
| 60 | Fold whole finished turn behind "Completed in 1m 4s"; modes Compact/Standard/Detailed/Verbose; failed turns never fold | same | M | DONE: `agent_activity_timeline.dart`, `tool_detail_service.dart` 38ceebc16, 5157b8ae0; failed turns stay open 9fbbb13c6 |
| 61 | Shimmer only on running text (300 ms delay, 1 s sweep, 500 ms rest), timer with tabular figures | `packages/client/ui-primitives/src/TextShimmer.*` | S | DONE: `lib/shared/feedback/text_shimmer.dart` 38ceebc16 |
| 62 | Tool row before run: "Preparing: Edit intro.md 1KB", then "+1 -1" | `packages/client/ui-tool/README.md:28` | S-M | DONE: `agent_activity_timeline.dart` 38ceebc16 |
| 63 | Shell card: no wrap, horizontal scroll, head+tail fold over 16 lines, ANSI SGR only, exit-code capsule only on failure | `ui-primitives/src/TerminalBlock.tsx`, `ui-tool/.../ExitCodeBadge.tsx` | M | DONE: `lib/features/chat/messages/answer_blocks/terminal_block.dart` 38ceebc16 |
| 64 | Diff card: 3 context lines, 9 rows before fold, no line diff over 256 changed lines | `ui-primitives/src/DiffBlock.tsx` | M | DONE: `lib/features/artifacts/widgets/diff_widget.dart` 9fbbb13c6, 38ceebc16 |
| 65 | Approval card replaces the composer; Enter = allow once, Esc = reject; buttons lock after first answer | `packages/client/ui-approval/` | S | DONE: `agents_action_approval_card.dart` 38ceebc16, b82c4737a |
| 66 | Question card in the composer seat, "(Recommended)" preselected, answers as a user bubble | `packages/client/ui-user-questions/` | M | DONE: `lib/features/chat/composer/chat_question_seat.dart`, `agents_question_card.dart` cb7bbee2f, 38ceebc16 |
| 67 | Busy Enter = Queue or Steer, Ctrl+Enter = the other; queue dock; double Esc in 500 ms = stop; draft clears only after the host accepts | `packages/client/ui-conversation/README.md:117` | M | DONE: `lib/features/chat/composer/queue_dock.dart`, `follow_up_queue.dart` cb7bbee2f (no queue in Agents threads by design, d592bd9c6) |
| 68 | One `/` + `@` menu with atomic chips (Backspace selects chip first) | `packages/client/ui-input-trigger/`, `ui-commands/` | L | DONE: `composer_trigger_menu.dart`, `chip_text_controller.dart` cb7bbee2f |
| 69 | Stats under composer: tok/s, "Cache hit 50%", context ring; fixed row height | `ui-conversation/.../ContextMeter.tsx`, `ui-chat/.../StatsPills.tsx` | S | DONE: `lib/features/chat/widgets/chat_stats_row.dart` 38ceebc16, dfe194198 |
| 70 | Mobile: no autofocus, after send focus the card (keyboard closes), inputs ≥16 px, no hover-only actions | `ui-conversation/README.md:75` | S | DONE: `chat_ui_mobile.dart` 38ceebc16 |
| 71 | Turn rail (one tick per user turn) for long chats, hidden under 900 px column width | `ui-chat/src/client/chat/TurnNavigator.tsx` | M | DONE: `lib/features/chat/messages/chat_turn_rail.dart` 38ceebc16, d5e719446 |
| 72 | Inbox status: "Approval / Plan review / Answer" label instead of time, unread dot; "last updated" = last user prompt | `packages/client/ui-workspace/README.md:30` | M | DONE: `lib/features/agents/thread/agents_wait_label.dart` 38ceebc16 |
| 73 | Turn footer: copy, like/dislike with 7 chips, "Branch into new conversation", token usage | `ui-chat/README.md:94`, `ui-message-feedback/` | S | PARTIAL: usage line 22a0816b5; fork-from-message in Agents 9d77413b6; thumbs removed 4e803fb6f. Missing: "Branch into new conversation" in normal chat |
| 74 | Spreadsheet preview (16 MiB, 250k cells, 15 s parse in a worker, "unsupported features" banner); Office to PDF on the host | `ui-sidebar-documentpreview/`, `packages/document/office-to-pdf/` | L | PARTIAL: `lib/features/artifacts/spreadsheet/widgets/spreadsheet_viewer.dart` cb7bbee2f. Missing: docx/pptx → PDF on host or server |
| 75 | Attachment rail: 64 px row, file cards 240x64 R16, single sent image 240 px long edge, aspect 1:4..4:1 | `packages/client/ui-attachment/README.md` | S | DONE: `message_bubble/cards.dart` `singleImageBox` 38ceebc16 |
| 76 | Mask API keys in sent bubbles (first 8 chars, eye toggle); regexes reusable | `ui-secret-mask/src/client/credential-formats.ts` | S | DONE: `lib/core/encryption/secret_mask.dart`, `masked_secret_text.dart` 38ceebc16 |
| 77 | Radius by height: 4/8/12/16/20/28, inner = outer - inset, 0.5 px hairline instead of border+shadow | `docs/ui-radius.md` | S | PARTIAL: `radiusForHeight` in `lib/shared/theme/constants.dart` 38ceebc16. Missing: used in 1 file; about 435 literal `BorderRadius.circular(n)` left; no 0.5 px hairline |
| 78 | Shortcut dialog (Mod+/), search + rebind, tooltips read the same registry | `packages/client/ui-shortcuts/` | M | DONE: `lib/app/shell/shortcut_registry.dart` 38ceebc16 |

## 6. Repo and process

| # | Idea | Harness path | Effort | Status 2026-12-02 |
|---|------|--------------|--------|---|
| 79 | `CLAUDE.md` symlink to `AGENTS.md`, short `AGENTS.md` per subtree | root, `docs/AGENTS.md`, `packages/AGENTS.md` | S | PARTIAL: `AGENTS.md -> CLAUDE.md` 6eb27bd38. Missing: no short `lib/`, `agents/`, `test/` AGENTS.md |
| 80 | "Where does a fact belong" tier table for docs | `docs/AGENTS.md` | S | DONE: `docs/AGENTS.md` 96e948aa7 |
| 81 | Word budgets for instruction docs, checked in CI | `scripts/doc-budgets.manifest.json` | S | DONE: `scripts/doc_budgets.json`, `test/repo_checks/doc_budget_test.dart` 96e948aa7 |
| 82 | Skill to remove leaked agent reasoning from comments | `.agents/skills/dsh-trim-cot-leakage/` | S | DONE: `.agents/skills/trim-cot-leakage` 96e948aa7 |
| 83 | `change-scope` script + skill: run only the tests that cover the diff | `scripts/change-scope.ts`, `.agents/skills/dsh-pre-push-checks/` | S-M | DONE: `tool/change_scope.dart` 96e948aa7 |
| 84 | Agent Notes: `{proposed,implemented,rejected,archived}/<kind>/yyyy-mm-dd-topic.md`, archived = frozen | `.agents/notes/README.md` | M | DONE: `docs/notes/{proposed,implemented,rejected,archived}` 96e948aa7 |
| 85 | `gen-X` + `gen-X --check` for every generated catalog (settings keys, OpenAPI, l10n) | `package.json`, `scripts/gen-*.ts` | M | PARTIAL: skills freshness test, l10n parity 96e948aa7. Missing: no generic `--check` for other generated catalogs (settings keys, wire/OpenAPI) |
| 86 | Persisted-type fingerprints (`persistence-schema.json`); digest change needs a dated change record | `docs/persistence-schema.json`, `scripts/verify-persistence-changes*` | L | PARTIAL: `test/services/local_cache_schema_test.dart` 96e948aa7. Missing: only the cache DB; no dated change record, no Supabase or payload types |
| 87 | Record/replay/refresh modes for real LLM exchanges, CI replay only | `vitest.snapshot.config.ts`, `snapshots/AGENTS.md` | M | OPEN: only hand-written fixtures (`api:tests/test_stream_integrity.py`). Missing: SSE cassettes, replay in CI |
| 88 | Ratchet baseline keyed by token fingerprint (`!`, `// ignore:`, `Any`) | `scripts/verify-no-unknown-casts.ts` | M | DONE: `tool/ratchet.dart`, `ratchet_baseline.json` 96e948aa7 |
| 89 | jscpd duplicate check (60 tokens, 6 lines), every ignore needs a reason | `.jscpd.json` | S | DONE: `.jscpd.json`, advisory CI job 96e948aa7 |
| 90 | Doc-ref + md-link checkers | `scripts/verify-doc-refs.ts`, `verify-md-links.ts` | S | DONE: `tool/verify_doc_refs.dart` 96e948aa7 |
| 91 | lefthook: pre-commit only on staged files, installs per worktree | `lefthook.yml`, `scripts/install-lefthook.mjs` | S | PARTIAL: `.beads/hooks/pre-commit` staged checks 96e948aa7. Missing: no lefthook or per-worktree install; tied to the beads hooks path |
| 92 | Benchmarks per user path, budgets as constants, memory-capped run | `benchmarks/AGENTS.md` | M | DONE: `docs/perf_budgets.json`, `scripts/perf_bench_table.py` 96e948aa7 |

## Start here

Cheap and big: 6, 4, 5 (cache), 23, 20, 21, 22 (reliability), 65 + 72 (Agents
phone), 69, 76, 77, 79, 82.

## 9. Status of ideas #93-#130 (re-read 2026-12-02)

Details and harness paths: `DEEPSEEK_HARNESS_DIFF_2026-12.md`, section 3.
Hashes are chuk_chat unless they say "api:".

| # | Idea (short) | Status 2026-12-02 |
|---|---|---|
| 93 | System prompt by section | DONE (gap only: changed memory part, MCP tool notes, retirement) 3a1cb709d |
| 94 | Rebuild system once after compaction | DONE 3a1cb709d |
| 95 | MCP tools on demand (loader + catalog) | DONE client 3a1cb709d (>30 tools or >20k chars) |
| 96 | Replayed thinking bound to prefix digest | DONE api:b28a979, bfa7b287b |
| 97 | Summarize on the model that answered last | DONE 3a1cb709d |
| 98 | `<system-reminder>` frame for injected context | DONE for new chats 3a1cb709d |
| 99 | User time zone per prompt | PARTIAL: sent in x_chuk (3a1cb709d, api:45f156f); server renders no time yet |
| 100 | Action cards from a fenced block | OPEN |
| 101 | Image byte budget | DONE 3a1cb709d (phone 3 MB, desktop 8 MB per message) |
| 102 | Files upload short timeout + inline fallback | OPEN (no Files API in use) |
| 103 | Subagent requests marked with session type / parent | OPEN |
| 104 | Bill tokens on a refusal | OPEN |
| 105 | Programmatic tool calling (`run_code`) for Agents | OPEN (L) |
| 106 | Prompt idempotency by client request id | DONE 40f110757 |
| 107 | Give back claimed input | DONE 40f110757 (side run cut by a crash: not yet) |
| 108 | Continue generating after transient failure | DONE chat 3a1cb709d, api:45f156f; Agents threads still send the old text |
| 109 | MCP reconnect when the session is forgotten | DONE client 3a1cb709d |
| 110 | Full failure-code table, retry invalid tool args | DONE 3a1cb709d, api:45f156f |
| 111 | Pairing that survives lost responses | OPEN |
| 112 | Classify web-fetch transport failures | OPEN |
| 113 | Rebuild chat window after failed update | DONE 3a1cb709d |
| 114 | Draft safe, recall sent draft | DONE 3a1cb709d |
| 115 | Archive idle sessions, compressed events | OPEN |
| 116 | Say why an agent is gone | DONE 40f110757 |
| 117 | Shared read/unread per session | DONE 40f110757 |
| 118-130 | Session panel, Timeline, todo reminder, side chat, cross-session messages, session tools, subagent capacity, default subagent model, fewer approval prompts, resume permissions, context rows, IM host dedupe, chat import | OPEN (Plane items) |

Related fixes found on the way: CHAT-205 (e0440dbc0) workspace git never
climbs into an enclosing repo; acb934240 spill mtimes.
