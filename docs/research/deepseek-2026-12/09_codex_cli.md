# 09. Codex CLI (openai/codex): what a DeepSeek harness can use

Read: 2026-12-23. Source: https://github.com/openai/codex, commit `e31a5d863f` (2026-12-23), Apache-2.0.
Old read: `f39e45e4a6` (2026-11-04), `docs/research/HERMES_AND_OTHER_AGENTS.md` section 2.
Only source code was read. No Codex program ran. Codex paths start at `codex-rs/`.
`RT` = `agents/runtime/src/chuk_agents_runtime`, `EX` = `agents/executor/src/chuk_agents_executor`.
Marks: MEASURED, DOCUMENTED, REPORTED, GUESS (see the brief). "DOCUMENTED" also means "the code says it".
Probes of our own code: `_scratch/deepseek-research/09/*.py` (local, not in git).

## 1. Result

1. Our `apply_patch` has three silent bugs. It answers `ok: true` and the file is wrong. One of them loses an edit (MEASURED).
2. DeepSeek ships its own Codex setup for Flash: `apply_patch` on, script tool only, 10,000 tokens per tool result.
   So the Codex patch format is not foreign to this model. This changes the usual advice "no patches for non-OpenAI models".
3. DeepSeek models often call the argument `input`. Ours is `patch`, and we refuse `input`.
4. We cut each tool result at 5,120 characters. Codex, and DeepSeek's own setup for it, use 10,000 tokens. That is about 8 times more.
5. After our summary, the prompt of the current task is gone (MEASURED). Codex keeps the newest user messages word for word.
6. Codex runs shell calls of one turn at the same time. Ours run one after the other. 1214 makes many parallel calls.
7. Codex lets a script run tool calls in parallel. A lock in our script client stops this.
8. New in Codex since November: a live list of open shell sessions, world state as differences, notes instead of a summary (off), background compaction (off).
9. Codex has a different prompt for almost each model. The differences are small rules against one known bad habit.

## 2. Findings

### 2.1 What is new since 2026-11-04

6,530 files changed. Most of it is plugins, voice, the reviewer ("Guardian"), Windows and the TUI. This part helps a harness:

| New or changed | Where | Default | Use for us |
|---|---|---|---|
| `<command_sessions>`: a short row with the ids of running and exited shells. It is sent again only when it changes. | `core/src/context/world_state/command_sessions.rs` | on | yes, see 2.4 |
| Goal text is no longer repeated in each continuation prompt. It is a separate context row, sent when needed. | `ext/goal/templates/goals/continuation.md`, `ext/goal/src/steering.rs` | on | small |
| Goal tools are loaded on demand. | `features/src/lib.rs` `defer_goal_tools` | on | we do this already |
| Second, shorter web search description. | `ext/web-search/web_run_compact_description.md` | per model | no |
| `ALL_TOOLS` with a separate TypeScript signature per tool. | `code-mode-protocol/src/description.rs` | off | idea for our script tool |
| Three new models (6.2 Sol, 6.2 Astra, 6.3 Astra) with new prompts. | `models-manager/models.json` | | see 2.6 |
| Hooks can charge cost for a model request. Hook failure policies. | `hooks/src/events/model_request.rs`, `hooks/src/engine/` | | no |

The apply-patch matcher did not change in this time. Path checks and the shell detection changed (`apply-patch/src/invocation.rs`).

These parts were in the old commit too, but our old read did not list them: background compaction, compaction after the
answer, the token-budget mode with notes, the "persistent mode" prompt, code mode for all current models.

### 2.2 Tools: what is tied to OpenAI and what is not

DOCUMENTED, all from the code at `e31a5d863f`.

| Tool | Description text (short) | Works on Chat Completions? |
|---|---|---|
| `exec_command` | "Runs a command in a PTY, returning output or a session ID for ongoing interaction." Arguments: `cmd`, `workdir`, `tty`, `yield_time_ms` (default 10,000, range 250 to 30,000), `max_output_tokens` (default 10,000), `shell`, `login`, permission fields. Only `cmd` is required. | yes, a normal function |
| `write_stdin` | "Writes characters to an existing unified exec session and returns recent output." An empty `chars` polls. An empty poll waits 5 to 300 s. | yes |
| `apply_patch` | "... can be used to edit files. This is a FREEFORM tool, so do not wrap the patch in JSON." It has a Lark grammar (`core/assets/tools/apply_patch.lark`). | no. The grammar needs Responses `custom` tools. As a function with one string it works. |
| `update_plan` | "Updates the task plan. ... At most one step can be in_progress at a time." Steps have `step` and `status`. | yes |
| `view_image` | "View a local image file from the filesystem when visual inspection is needed." | yes, but the result needs an image in a tool output |
| `tool_search` | "Searches over deferred tool metadata with BM25 and exposes matching tools for the next model call." Lists the sources (MCP servers), not the tools. Default limit 8. | no. It needs the Responses type `tool_search`. |
| `exec` (code mode) | "Run JavaScript code to orchestrate/compose tool calls". All other tools are functions in the script. Freeform with a grammar. | the idea yes, the freeform input no |
| `web.run` | Hosted search with rules when to browse and how to cite. | no, hosted by OpenAI |

- **Codex speaks only the Responses API.** `wire_api = "chat"` gives an error (`model-provider-info/src/lib.rs:115,137-149`).
- **Unknown models get a small tool set.** `models-manager/src/model_info.rs:100` (`model_info_from_slug`): no `apply_patch` tool,
  no tool search, no code mode, tool output cut at 10,000 **bytes**, the old generic prompt (`models-manager/prompt.md`).
  That prompt still tells the model to use `apply_patch`. The program is on the PATH for this case (`arg0/src/lib.rs:31`), and
  the shell tool catches a shell call of `apply_patch` and runs it as the real tool
  (`core/src/tools/handlers/unified_exec/exec_command.rs`, `intercept_apply_patch`).
  In our shell the same command gives "command not found" (MEASURED, `alias_probe.py`).
- All 15 models in the catalogue have the freeform patch tool. 14 of 15 use `code_mode_only`. Only GPT-5.5 calls tools directly.

### 2.3 Patches and DeepSeek

**DeepSeek supports this format itself.**

- DOCUMENTED: DeepSeek's own API has the Responses format. It accepts one custom tool name: `apply_patch`, "for Codex compatibility".
  Other names give a 400 error. https://api-docs.deepseek.com/guides/responses_api/ (read 2026-12-23).
- DOCUMENTED: DeepSeek publishes a model file for Codex. For `deepseek-flash` (= 1214 today): `apply_patch_tool_type: "freeform"`,
  `tool_mode: "code_mode_only"`, `supports_parallel_tool_calls: true`, output limit 10,000 tokens, effort `high`, 95 % of the
  window usable. For V4 Pro: the same, but no code mode.
  https://api-docs.deepseek.com/quick_start/agent_integrations/codex.md
- This is a sign that Flash saw the format in training. DeepSeek does not say so. GUESS.
- We use Chat Completions through other hosts. There the patch travels as a JSON string in a normal function. The grammar does not
  help us, so our parser must be tolerant.

**Numbers for models that are not from OpenAI.**

| Result | Model | Mark, source |
|---|---|---|
| 14 % of `apply_patch` calls came with the key `input` and were rejected while the argument was named `patch` (2,226 runs). DeepSeek Harness then renamed the argument to `input`. | DeepSeek models, version not named | MEASURED by DeepSeek, `deepseek-harness` `.agents/notes/archived/feature/2026-09-28-apply-patch-file-editing.md` |
| Pass rate against patch: hashline is 5 points **worse** than patch and 8.3 points worse than search/replace. So replace > patch > hashline. | DeepSeek V3.2, 180 tasks x 3 | MEASURED, https://blog.can.ac/2026/02/12/the-harness-problem (2026-02-12) |
| Patch failures 50.7 % and 46.2 % | Grok 4, GLM-4.7 | MEASURED, same post |
| 14 of 16 models do better with hashline than with patch. DeepSeek V3.2 is one of the two exceptions. | 16 models | MEASURED, same post |

I found no edit-format numbers for V4.1 Flash 1017 or 1214. The order for V3.2 supports our set: `edit_file` first, `apply_patch` for many places.
Hashline is not worth work for DeepSeek on this evidence.

**Our `apply_patch` (`RT/file_patch.py`) against the Codex matcher.** MEASURED with `patch_probe.py` and `alias_probe.py` on our real tool:

| Case | Our result | Codex |
|---|---|---|
| Two `*** Update File` sections for the same file | **`ok: true`, "Applied 2 file operation(s)", the first edit is lost** | refuses the patch: "multiple operations target f.py" (`apply-patch/src/invocation.rs:182`) |
| Context line with wrong indentation (matched by the trim pass) | **`ok: true`, the file gets the wrong indentation** | keeps the lines of the file (`file_update.rs:130`, `context_line_indices`) |
| CRLF file | **`ok: true`, the lines in the hunk become LF** | keeps the line ends per line (`text_file.rs`) |
| Argument `input` instead of `patch` | refused | not possible (freeform) |
| Patch inside a Markdown fence | refused | refused too |
| `apply_patch <<'EOF'` in the text | refused; only a bare `<<'EOF'` works | accepted when it comes as a shell command |
| `@@ -1,2 +1,2 @@` (git style) | refused, "not found" | refused too |
| No `*** End Patch` at the end | refused | refused too |

Cause of the first bug: the check phase reads the file from disk for each section (`file_patch.py:359`). The second section
does not see the first change. Then both results are written, and the last one wins.
Cause of the second: `replacements.append((found, len(pattern), new_lines))` (`file_patch.py:292`) writes the context lines of the patch too.
The second bug is bad for Python and YAML. It also changes curly quotes and dashes in lines that the model did not want to change.
Our module is a port from DeepSeek Harness, which is a port from Codex 0.158. DeepSeek Harness simulates the state of each file in memory
(`packages/fs/tool-fs/src/patch/preflight.ts:23-37`), so two sections for one file work. Our port lost this. Copy their way, not the refusal of Codex: it saves a round.

### 2.4 Shell

- DOCUMENTED: one tool for short and long commands. After `yield_time_ms` the model gets the output so far and a session id. The command goes on.
  We have three parts for this: `run_command`, background jobs, and a tmux shell (`RT/shell_tools.py`). A command that passes its
  timeout becomes a job by itself. The effect is the same. I see no reason to change our tools.
- DOCUMENTED: `exec_command` and `write_stdin` both say `supports_parallel_tool_calls = true`. All shell calls of one turn run together.
  Ours: `run_command` and `python` are not in `CONCURRENCY_SAFE_TOOLS` (`RT/registry.py:147`), so each one is a barrier.
  DeepSeek names parallel calls as the main gain of 1214 (https://api-docs.deepseek.com/news/news261214/). It gives no number for shell calls alone.
- DOCUMENTED: `<command_sessions>running 3 5 | exited; poll to collect 7</command_sessions>`. At most 16 ids, under 2 KB, added at the end of the
  history only when the state changes. We wake the agent when a job ends, but no row lists the open jobs and shells.
  After a summary the model can forget them.
- DOCUMENTED: the model can set the output size per call (`max_output_tokens`). Ours can not.

### 2.5 Tool output and context

**Output limit.** DOCUMENTED: 10,000 tokens for each known model, cut in the middle, with a header
`Warning: truncated output (original token count: N)` and `Total output lines: N` (`utils/output-truncation/src/lib.rs`).
The 1 MiB raw buffer is separate (`core/src/unified_exec/mod.rs:77`). Codex estimates 4 bytes per token.
Ours: 4,096 + 1,024 characters (`RT/tool_spill.py:42,45`), also for `read_file`, plus a file for the rest. We are better at the rest (Codex throws
it away), but the first part is about 8 times smaller. The likely effect: more read rounds. GUESS, no test.

**Compaction.**

| | Codex, local path | Ours (`RT/context.py`) |
|---|---|---|
| Trigger | 90 % of the window, or a lower limit from the config; also after a final answer when `model_post_turn_compact_threshold_percent` is set (off) | 75 % of a small window, 50 % from 512k on; the job starts early in the background |
| Who writes it | the same model, with the same history plus one user message, so the prefix is a cache hit | a cheap model with a rendered transcript |
| Prompt | 67 words: progress and decisions, constraints and preferences, next steps, critical data. "Be concise, structured, and focused on helping the next LLM" | fixed 10 sections, about 170 words of rules |
| What survives | **the newest user messages word for word, up to 20,000 tokens** (`core/src/compact.rs:71`; 64,000 on OpenAI's own server path), then the summary. No assistant text, no tool results. Session context is added again. | system prompt, the FIRST user message of the session, the summary, a tail of at most 10,000 tokens |
| Too long to summarise | drop the oldest item and try again | trim without a model |

MEASURED (`compact_probe.py`, our ladder with a 32k window): after a tier-2 summary the prompt of the current task and a message that the
user sent during the work are both gone. Only the summary can carry them. The first message of the session stays, and that can be an old, finished task.
The docstring says that "the original request stays verbatim". This is true only for the first task of a session.
With the 1M window of 1214 this is rare, but it hits the longest tasks, and those matter most.
Codex also tells the model about this in the system prompt: "you will still see all prior user requests. Treat the most recent user message as the
latest steering for the active task ... Do not restart from scratch, redo completed work".

**Notes instead of a summary (token-budget mode).** DOCUMENTED, off by default (`models.json` `token_budget`, `ext/history-notes/`).
- The model keeps a checkpoint with a `notes` tool: goal, decisions, progress, next steps, and the ids of the open user requests.
- At 6,144 tokens left it gets a reminder. At the limit it gets one forced prompt: write the note now, then call `new_context`.
- The new window starts empty. A read-only `history` tool finds old items by window id and item id.
- Our `transcript/` folder is already such a history tool. What we lack is the forced note before the cut.
- No numbers are published. I would not copy the mode before a test. The aux summary is the safer base.

**Budget messages.** Codex has `get_context_remaining`, a row "You have N tokens left in this context window.", and a budget row for all agents together.
We have `WRAP_UP_NOTE` and `LAST_STEP_NOTE` for steps and tokens (`RT/loop.py`). That is enough.

**World state.** DOCUMENTED (`core/src/context/world_state/`): each part of the context (permissions, mode, tools, skills, date, sessions) has an id
and a hash. Before each request Codex compares and appends only the parts that changed, with a sentence such as "These instructions replace all
previously provided ...". When a part ends, it says "... no longer apply". The start of the prompt never changes.
We do this for the clock, the recall and the skills, each in its own way. One common mechanism would be cleaner. It gives no direct gain today.

### 2.6 A prompt per model

15 models, 9 different base prompts (2,744 to 3,973 words). What the differences show (DOCUMENTED, `models-manager/models.json`):

- **Small models get a hard rule where large ones get a judgement.** 6 Sol: "Do not write tests for reversible, low-impact changes ...".
  6 Luna: "Do not add or run tests unless the user asks you to test or verify implementation."
- **A rule answers one seen habit.** 6.1 Sol = 6 Astra plus one paragraph: "Avoid unnecessary apologies and self-blame."
  5.5 has the famous line against goblins and pigeons. Newer prompts dropped it.
- **Newer prompts lose tool rules and gain rules about finishing.** `apply_patch` is in the 5.5 and 5.6 prompts and not in the later ones.
  6.3 Astra is 28 % shorter than 6.2.
- **Settings are per model too:** output limit, default effort, tool mode, compaction window, even the text of the multi-agent role.
- **DeepSeek did not write a new prompt for Codex.** The Flash file has OpenAI's prompt for 6 Astra from November with one changed
  sentence, even "an agent based on GPT-6" (I compared the texts line by line). V4 Pro has the 5.6 prompt with one changed letter.
  So this file tells us about settings. It is not proof that the prompt text is good for DeepSeek.

For us: keep one base prompt, and add a short block per model family with rules for habits that we measured. `RT/prompt.py` has one text for all models today.
Report 20 lists a paper (arXiv 2608.15089) where rules made for GPT did nothing on V4 Flash and rules adapted to it gave about 5 points. I did not read that paper.

Two texts from 6.3 Astra are general and fit a model that stops too early:

> "On challenging or open-ended tasks, before ending your turn, ask yourself what you would do next if the user simply replied 'keep going.' If that would
> meaningfully improve, complete, or verify the requested result and is within scope, do it now".

> "If your final response before ending the turn is a suggested next step, a plan, a request to the user for a routine decision ... take these steps yourself".

### 2.7 Goals: work until done, and check

DOCUMENTED (`ext/goal/`). Same base as ours: active goal, continuation after each natural end, "blocked" only after three equal rounds. Differences:

| Codex | Ours (`RT/goal.py`, `EX/goal_driver.py`) |
|---|---|
| Each round starts with a **no-progress check**: was the last round progress, a verified wait, or nothing? A plan or a status text is "no progress". A wait counts only when a live process was polled now. | not in `goal_round_prompt` |
| Completion audit: write down each requirement, find the evidence for each, "uncertain or indirect evidence is not achieved", "do not redefine success around a smaller task" | one sentence, plus our **goal judge** |
| Goal becomes blocked after repeated empty answers or a turn error | an error disarms; empty rounds go on until the round limit (50) |
| Token budget with its own closing prompt | round limit only |
| No second model checks the work | the judge checks (`RT/goal_judge.py`): better than Codex |

A gap in our driver: when a goal round only started a background job and then ended, the driver starts the next round at once
(`EX/goal_driver.py`, `after_run` checks other runs, not jobs). The model must then poll or invent work. A job end wakes the agent anyway.
I read this in the code. I did not run it.

### 2.8 Subagents

DOCUMENTED (`core/src/tools/handlers/multi_agents_spec.rs`, `prompts/src/multi_agent_instructions.rs`).

- Six tools: `spawn_agent`, `send_message` (no new turn), `followup_task` (starts a turn), `wait_agent`, `interrupt_agent`, `list_agents`.
  Agents have path names (`/root/task1/task_3`), and any agent can write to any other.
- `fork_turns` is `all` (default) or `none`. A fork with full history can not change the model or the effort, so the cache stays valid.
- `wait_agent` does not return the result. It only says that something arrived. It ends early when the user writes. "Prefer longer waits (minutes)".
- All agents share one folder.
- The older v1 text has the best rules for when to delegate: first decide what you do yourself now, never hand off the task that
  blocks your next step, separate write areas, do not wait by reflex, do not redo the work of a subagent.
- It also says: "Requests for depth, thoroughness, research ... do not count as permission to spawn."

Ours has the parts that matter: fork, steering, background results, schemas, worktrees. Agent-to-agent messages exist in `RT/peer_tools.py` for real agents.
Our tool text gives no rule for when to delegate. A short version of the v1 rules costs about 80 tokens.

### 2.9 Code mode against our script tool

| | Codex `exec` | Ours `run_tool_script` (`RT/codemode.py`) |
|---|---|---|
| Language | JavaScript in V8, no files, no network | Python in the sandbox |
| Tools inside | all: shell, patch, MCP, images | 11 fixed tools; no shell, no patch, no MCP, no browser |
| Parallel calls | `await Promise.allSettled([...])`, and the prompt asks for it | **serial**: one lock around send and receive (`codemode.py:238`). The host side has one thread per connection and allows 16. |
| Long scripts | gives output early, then `wait` | timeout, 120 s, max 600 s |
| State between scripts | `store` / `load` | files in the workspace |
| Finding tools | `ALL_TOOLS`, or `tools.tool_search(...)` inside the script | `tools.available()` |

One more point is important for cost. In code mode the `tools` array never changes, because each new tool is only a function in the script.
In our design `search_tools` adds a tool to the array, and the chat template puts tools before the history. So each new tool is a full cache miss
(known, see report 20). A script that can call deferred read-only MCP tools avoids this.
Reports 01 and 20 have the numbers for script tools on DeepSeek. They are mixed: good for many similar calls, not better for coding.

### 2.10 Memories, sandbox and approvals: only what is new

- The short memory prompts (`memories/write/templates/memories/*_v2.md`) warn against general claims. "show me the plan before editing this" must be stored
  as a request for that task, not as "the user prefers plans". This is a good rule for `RT/memory.py` and the topic memory.
- Rejection text for the reviewer: "Do not bypass this rejection through a workaround or indirect execution. Continue with any materially safer alternative and
  complete unaffected work without asking for confirmation." Useful for `RT/auto_review.py`.
- Guardian V3 collects evidence on a message board for a live reviewer. It is large and runs in shadow mode. Not for us.

## 3. What to copy

| # | Idea | Source | Our file | Status today (checked) | Expected effect on DeepSeek | Effort | Prio | Licence |
|---|---|---|---|---|---|---|---|---|
| 1 | Fix the three silent patch bugs: apply repeated sections in order in memory, keep the context lines of the file, keep line ends. Add the cases as tests. | Codex `apply-patch/src/file_update.rs`, `text_file.rs`; DeepSeek Harness (MIT) `packages/fs/tool-fs/src/patch/preflight.ts` | `RT/file_patch.py` | BUG, measured | no lost edits, no broken Python; the model can not see this error today | S | P1 | Apache-2.0, keep notice |
| 2 | Name the argument `input`, accept `patch` too. Accept a Markdown fence and the `apply_patch <<'EOF'` wrapper. | DeepSeek Harness note 2026-09-28; `arg0/src/lib.rs` | `RT/tools.py:174`, `RT/file_patch.py` | MISSING | up to 14 % fewer refused patch calls (their number) | S | P1 | MIT / Apache-2.0 |
| 3 | Larger tool results: up to about 10,000 tokens for `read_file` and the shell, and an optional size argument. Keep the spill file. | `utils/output-truncation`, DeepSeek's model file for Codex | `RT/tool_spill.py:42` | 5,120 characters | fewer read rounds; more cached tokens per round. Test first. | S | P1 | idea |
| 4 | Keep the newest user messages word for word at a summary (current task, steering), up to about 20,000 tokens | `core/src/compact.rs` `build_compacted_history` | `RT/context.py` `_summarize_middle`, `_deterministic_trim` | MISSING, measured | long tasks keep the real order and the limits of the user | M | P1 | idea |
| 5 | Parallel calls inside a script: one connection per thread, or `tools.gather(...)` | `code-mode-protocol/src/description.rs` | `RT/codemode.py:238` | serial | faster fetch of many pages; host side is ready | S | P2 | idea |
| 6 | Read-only shell calls of one turn run together (allow list of commands, or a `read_only` flag that the shell rules check) | `exec_command.rs:172` | `RT/registry.py:147`, `RT/pai/tools.py` | barrier | less waiting with 1214. Codex runs all shell calls together; I would not go that far. | M | P2 | idea |
| 7 | No-progress check and requirement audit in the goal round. Stop after 2 empty rounds. Do not start a round while a job of the session runs. | `ext/goal/templates/goals/continuation.md` | `RT/goal.py`, `EX/goal_driver.py` | PARTIAL | fewer idle rounds, fewer false "done" | S | P2 | Apache-2.0, keep notice for text |
| 8 | "Keep going" test and "take the next step yourself" | `models.json`, 6.3 Astra | `RT/prompt.py` | MISSING (`# How you work` has only "send it only when the work is done") | fewer early stops; test, it can also make short tasks longer | S | P2 | Apache-2.0 |
| 9 | A block of prompt rules per model family, plus the settings per model (output limit, effort) | `models.json`, `prompts/src/model_messages/` | `RT/prompt.py`, `RT/model.py` | one prompt for all | place for rules from the live tests | M | P2 | idea |
| 10 | Row with open shells and jobs, sent only when it changes | `world_state/command_sessions.rs` | `RT/shell_tools.py`, `RT/loop.py` | MISSING | no forgotten servers after a summary | S | P2 | idea |
| 11 | Deferred read-only MCP tools inside scripts, found by a search in the script | `core/src/tools/handlers/tool_search.rs` `search_code_mode` | `RT/codemode.py`, `RT/tool_search.py` | 11 fixed tools | no cache miss for a new tool | M | P2 | idea |
| 12 | Short rules for when to delegate | `multi_agents_spec.rs`, v1 text | `RT/subagents.py` (`DELEGATE_SCHEMA`) | MISSING | fewer bad handoffs | S | P3 | Apache-2.0 |
| 13 | Tell the model after a summary that the task goes on and that the newest user message steers | `models.json` "Working with the user" | `RT/context.py` `SUMMARY_PREFIX` | only a label | fewer restarts | S | P3 | Apache-2.0 |
| 14 | Memory rule: store the request with its task, not as a general wish | `stage_one_system_v2.md` | memory prompts | not checked in detail | fewer wrong preferences | S | P3 | Apache-2.0 |

**Do not copy:** the freeform grammar tools and `tool_search` as a wire type (Responses only), the notes mode before a test, the shared folder for subagents
(our worktrees are safer), Guardian V3, the prompt text as a whole.

## 4. Open questions

1. **How often does 1214 use `input` on our hosts?** The 14 % come from DeepSeek's own tests and the model version is not named. Our logs can answer it.
2. **Is the first patch bug visible in real threads?** Look for patches with two sections for one file in stored tool calls.
3. **Edit format for 1214:** nobody published numbers. A small test (edit, patch, whole file; 50 tasks) would settle the order.
4. **DeepSeek's documents disagree.** Their Codex file sets code mode for Flash, and the code-mode tool `exec` is a custom tool. Their API page says
   that only the custom name `apply_patch` is allowed. One page is out of date, or the server has an exception. I could not test this.
5. **Codex as a harness for DeepSeek is not the best one in the numbers we have.** Reports 04 and 20 list the vendor paper (arXiv 2609.19969,
   first V4.1 Flash): Codex 65.6 / 84.1, the lowest or near the lowest of eight harnesses, a bash-only agent 74.2 / 90.3. I did not read the paper.
   So take single mechanisms from Codex, not the whole design.
6. **OpenAI publishes no ablations in the repo.** All prompt lessons in 2.6 are read from differences between texts. The reasons are my inference.
7. The clone has no history between the two commits. I can say that something changed, not when.
8. The larger output limit (row 3) can cost more on hosts with a weak cache discount. Report 20 has the prices per host.
