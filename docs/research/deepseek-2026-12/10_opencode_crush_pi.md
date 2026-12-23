# 10: opencode, Charm Crush and pi with DeepSeek

Date: 2026-12-23. Code read, not run: opencode `3bb12c0c` (v2.6.7, MIT; before: `27dd925`, v2.2.5), Crush
`815e0190` (FSL-1.1-MIT), pi `8b3b5252` (MIT), oppi `94b1db22` (Apache-2.0). Our tree: `79886329f` plus the
uncommitted `registry.py` of today. "Board" = the Harness Leaderboard of J. Niklaus, release v0.1.22 of 2026-12-23.
**The board model is `DeepSeek-V4.1-Flash`. By the repository name these are the 0910 weights, not 1017 or 1214.**

## 1. Result

1. **Do we give DeepSeek too many tools and too much prompt? The size is not our problem.** We send 6.7 k tokens and 16
   tools in the offline build. pi sends 1.3 k and 4, opencode 2.9 k and 11 (+ code mode). On V4.1 Flash the board shows no gain
   for "small": bigger opencode is +2.7 points on pi [-0.4, +5.6], DeepSeek Harness (34 tools) +2.5 [-1.1, +6.0]. Both can be chance.
2. **The behaviour of the few core tools is what counts.** oppi is pi with rebuilt tools and a shorter prompt. It beats pi by
   +5.0 points [+2.0, +8.1] on V4.1 Flash. It changes output cutting, edit results, aliases and timeouts.
3. We are weak exactly there: `edit_file` is hidden, matches only exact text, gives a bare error, and does not show the change.
4. We cut long output to 4,096 characters of head and 1,024 of tail. oppi found the last error in the tail in 66 % of long outputs.
5. Bash-only gives our model no gain: 23.8 against 28.9 for DeepSeek Harness on Terminal-Bench 4 (wide spread), level with pi on the board.
6. Reasoning passback is worth a lot. opencode and pi send it, with an empty string for turns without reasoning. Crush: not checked.
7. Our prompt has faults that matter more than its length: two rules contradict each other, and `run_command` requires a field that it does not define.
8. Crush is source-available with a no-compete clause. Take ideas only, no code.

## 2. Findings

### 2.1 Size of the fixed prefix

Real DeepSeek tokenizer, JSON tool definitions without the text that the chat template adds. MEASURED by us, script
`_scratch/deepseek-research/10/count.py`. The pi, oppi and opencode texts are rebuilt by hand from the source, so expect about 5 % error.

| Harness | System | Tools | Number | Sum |
|---|---|---|---|---|
| **Ours, fresh session, offline build** | 3,663 | 2,990 | 16 | **6,653** |
| Ours, a stored session with skills (October copy) | 4,253 | 2,990 | 16 | 7,243 |
| opencode 2.6.7, DeepSeek, direct tools | 379 | 2,520 | 11 | 2,899 |
| Crush, compact prompt (the default) | 1,494 | see below | about 20 | about 9-10 k with all tools (their number) |
| Crush, full prompt (off by default) | 3,920 | | | 21.7 k before the cut (their number) |
| pi | 547 | 722 | 4 | 1,269 |
| oppi | 223 | 584 | 4 | 807 |

- opencode adds the `execute` tool (about 290 tokens) and a catalog of code-mode tools. We did not count the catalog.
- Our bench disables MCP, the browser and the app tools. Report 17 counted **34 declared tools and 5.2 k tool tokens** in real
  runs of weeks 51 and 52 (size / 4). 2.1 k of these belong to tools that 1017 never called. So production is about 2.4 k above the bench.
- An independent audit gives the same order: Codex 15.1 k / 23 tools, Claude Code 8.5 k / 22, DeepSeek Harness 6.5 k / 34, opencode
  5.2 k / 10 (v1.19.5), pi 1.2 k / 4 (DOCUMENTED, arXiv 2612.02442, table 1, 2026-12). We are in the middle.
- Our biggest parts: `# Online research` 683 tokens, `# How you talk to the user` 284, `# Your workspace` 274, `# How you work` 259;
  `web_fetch` 368, `run_command` 302, `memory` 282, `python` 228.

The database was the existing October copy, copied again to our folder. The live database was not opened.

### 2.2 Does "small" help DeepSeek? The measurements

**Board, V4.1 Flash, 585 scored attempts per cell** (Terminal-Bench 2.1 + DeepSWE 1.1; MEASURED by the board,
<https://huggingface.co/buckets/harness-hub/harness-leaderboard/tree/results>, read 2026-12-23):

| Harness | Low | High | $ per pass, high | Prefix |
|---|---|---|---|---|
| oppi (4 tools) | 71.4 | **74.5** | 0.106 | very small |
| DeepSeek Harness (34 tools) | 69.4 | 71.5 | 0.120 | medium |
| Codex (23 tools) | 68.8 | 70.5 | 0.103 | big |
| opencode 2.2.6 (11 tools + code mode) | **71.7** | 69.6 | 0.104 | small |
| mini-swe-agent (bash only) | 68.1 | 68.5 | 0.163 | very small |
| pi 1.2.0 (4 tools) | 67.6 | 68.4 | 0.176 | very small |
| Crush 1.0.0 | 61.7 | 61.9 | 0.103 | medium |

One cell has an interval of about +-6 points. So we compared pairs on the same tasks (bootstrap over tasks, low and high
together, 4,000 draws; MEASURED by us from the public trial files; not corrected for the number of comparisons):

| Pair | Difference in points | 95 % |
|---|---|---|
| oppi - pi | **+5.0** | +2.0 to +8.1 |
| oppi - bash only | +4.7 | +1.5 to +7.8 |
| opencode - pi | +2.7 | -0.4 to +5.6 |
| pi - bash only | -0.3 | -3.8 to +3.1 |
| opencode - Crush | +8.8 | +5.4 to +12.6 |
| DeepSeek Harness - pi | +2.5 | -1.1 to +6.0 |

Limits of this data:

- oppi was designed from failures on these same tasks. The board says that itself. Its lead is not a held-out result.
- About half of pi's V4.1 Flash attempts ran on an older setup with a wrong context window. The gap is "not the extension alone" (board changelog).
- The tasks are coding without a user. They say nothing about browser, mail or chat work.

**Freehand** (Microsoft, MIT, about 200 words of prompt, one bash tool; arXiv 2612.02442, table 8; MEASURED by the authors).
Frontier models gain. V4.1 Flash loses: 23.8 +- 6.3 against 28.9 +- 7.3 for DeepSeek Harness (63 tasks, 5 rounds). The weights version is
not given in the parts we read. The paper calls presets "a crutch" that weaker models need. We found no significance test for the DeepSeek pair alone.

**Tool count on 1214:** 5, 20 and 60 visible tools gave 0 wrong tools in 45 calls (MEASURED, report 18, one host, small sample).

**Cost.** In a 504-session study a smaller first prompt was 39 % smaller at turn 1, 2 % at turn 3 and gone by turn 12. The number of
calls and the size of tool output set the bill (MEASURED, arXiv 2612.11850, section 5; Claude models, so only the mechanism carries over).
Report 17 puts our never-used tools at about 2 cents for 1,300 calls.

**What pi itself shows.** Zechner argues that frontier models know what a coding agent is, so 10,000 prompt tokens are not needed. His proof is one
Terminal-Bench 2.0 run with **Claude Opus 4.5** (<https://www.mariozechner.at/posts/2025-11-30-pi-coding-agent/>, 2025-11-30). It has
no ablation and no DeepSeek. The pi repository has an eval for code mode against `tool_search`
(`packages/evals/evals/codemode-tools.eval.ts`), but we found no published result for it.

**Answer to the main question.** Do not cut our prompt to pi's size to get quality. There is no evidence for it on this model, and some against it.
Do remove text that is wrong, contradictory or never used. Spend the work on the core tools (2.4 to 2.6).

### 2.3 What happens when the model is DeepSeek

| Point | opencode | Crush | pi | Ours |
|---|---|---|---|---|
| System prompt | Base prompt only. Special texts exist for GPT, Claude, Kimi, Muse, Trinity (`core/src/plugin/optimize.ts`), none for DeepSeek | One prompt for all | One prompt for all, plus one line that names the model | One prompt for all |
| Effort | `low`, `high`, `max` + `thinking.type` (`core/src/variant.ts:170`) | `reasoning_effort` + `thinking`; on Fireworks never both, "break if we set both" (`agent/coordinator.go`, provider switch) | `low`, `high`, `max`; `thinking.type` (`ai/catalog/families/deepseek.ts`) | see report 16 |
| Reasoning passback | Required for DeepSeek by provider, URL or model id (`ai/src/protocols/openai-chat.ts:695`) | In library `fantasy`, not in the clone; not checked | Required (`ai/catalog/providers/deepseek.ts`) | Runtime sends it, but `api_server` drops it (report 16) |
| Turn without reasoning | Sends `reasoning_content: ""` (`openai-chat.ts:599`) | not checked | Sends `""` (`openai-completions.ts:1302`) | Only stored text; the empty case needs a check |
| New rules in mid-session | `role: system` in place, cache stays (`openai-chat.ts:703`) | not found | Same, for Flash only (`providers/deepseek.ts:51-56`) | User-role rows such as `[clock]` |
| Output limit field | `max_tokens` | library | `max_tokens` | API side |
| Waiting | 10 min for headers, 15 min between chunks (`core/src/provider.ts:99-117`) | Separate budgets for first part, idle and keep-alive only (`agent/request_guard.go`) | not checked | see report 03 / 16 |
| Schema changes | none for DeepSeek | none | `strict: "prefer"` on edit, write and shell tools | none |
| Cache | Tools and catalog first, date and folder late, agent last (`session/context.ts:266`); optional warming | Optional warming in long tool runs | Warming on by default, but not for DeepSeek: its catalog entry has no cache lifetime | Stable prefix, `[clock]` after the prompt: good |

Two notes on this table:

- **The size of the passback effect.** The board fixed a setup fault that hid the old reasoning from the model in Copilot CLI. V4.1 Flash went
  from 56.3 to 70.3 at high and from 61.1 to 66.8 at low. OpenHands SDK went from 55.4 to 71.6 at high, but there the provider changed too
  (MEASURED, board changelog, 2026-12-01). This supports fixing the drop in `api_server` first.
- pi's authors probed the system message rule live: Flash keeps a later system message in place with its cached prefix, V4 Pro moves it to the
  front (REPORTED, code comment). The opencode catalog marks 1214 as able on Baseten, Together, DeepInfra and Novita, and not on
  Melious and OpenRouter (DOCUMENTED, `models-dev/snapshot.txt`). Test each host before use.

### 2.4 Tool sets, results and limits

**opencode**, 11 direct tools for DeepSeek: `read, edit, write, shell, glob, grep, webfetch, websearch, skill, subagent, question`.
GPT-5 and newer get `patch` instead of `edit` and `write` (`core/src/tool/model-policy.ts`). Everything rare (MCP, automations, sessions,
artifacts) sits behind one `execute` tool that runs JavaScript. An experiment, `full_codemode`, moves even `read` and `shell` there. It is off in releases.
- Limit 2,000 lines or 50 KiB, head **and** tail kept, full text in a file (`tool-output.ts:14`).
- `read` helps on a wrong path: it names the nearest existing folder, up to 3 similar names, and tries the path under the project root (`tool/plugin/read.ts:230-330`).

**Crush**, about 20 tools by default. What changed in December 2026 is the interesting part:
- Prompt and tools went from 21.7 k to 10 k tokens on 2026-12-14. "Evals across five models pass more probes than before" (REPORTED,
  PR 4645; no numbers, models not named there).
- `multiedit` became an optional `edits` list in `edit`. 22 % of real calls carried one edit only. Small models did better with one tool (REPORTED, PR 4629).
- Seven LSP tools became opt-in: "Real sessions call them rarely and they fail often" (`config/config.go:1513`).
- A test fails when the default tools pass 24 KiB (`agent/tool_footprint_test.go`).
- Their guide for new tools has two measured warnings (REPORTED, `.agents/skills/new-tools/SKILL.md`; model Qwen3-Next): a required `action` field that switches
  between jobs cut success from 10/15 to 3/15. A backticked tool name used as a verb made the model write the call as text: 11/19 to 1/20.
  Report 18 did not see the first effect on 1214 (action field: no difference).
- Result cap: a tenth of the context window, 6,000 bytes to 256 KiB (`agent/capped_tool.go`).

**pi**: `read, bash, edit, write`. `codemode` and `tool_search` are built in, but not active (`docs/settings.md:45-55`). Limit 2,000 lines or 50 KB, tail only for bash. No to-do list, no plan mode, no subagents, no permission prompts.
The rest comes from extensions.

**oppi** (Hugging Face, one file of 416 lines, `extension/oppi.ts`). Its table gives a reason from board trajectories for each change (REPORTED by its makers; mixed models):

| Finding | Change | Ours today (checked) |
|---|---|---|
| Last error in the tail in 66 % of long outputs, first error in the head in 33 % | 12,000 characters, 1/3 head, 2/3 tail, cut at line ends, with file path and a `grep` / `sed` hint | 4,096 head + 1,024 tail, cut in mid-line (`tool_spill.py:42`) |
| A bare "success" after an edit leads to a re-read in 15-27 %, with a diff in 9-12 % | Edit result shows the changed lines, max 3,000 characters | Only "has been updated". We make the diff, then remove it as `_ui` (`file_edit.py`, `pai/tools.py:135`) |
| Several edits in one call save calls | `edits[]` | One edit per call; `apply_patch` can do more, but is hidden |
| Wrong argument names | Accepts `file_path`, `cmd`, `old_string` and others; error lists all fields | Error lists all fields (new today, `registry.py:488`); no aliases |
| Progress bars | Keeps only the text after the last `\r` | Docker shell turns `\r` into new lines, so each step becomes a line (`shell_channel.py:344`) |
| Commands without a limit | 300 s default | 120 s, then the same process goes on in the background: better |
| Fixed cost | About 820 tokens | 6.7 k |

### 2.5 The edit tool

| Step | opencode | Crush | pi | Ours |
|---|---|---|---|---|
| Exact | yes | yes | yes | yes |
| Quotes, dashes, special spaces | yes | no | yes | only `apply_patch` |
| Trailing spaces | yes, whole lines | yes | yes | only `apply_patch` |
| Indentation | no | yes, and re-indents the new text | no | only `apply_patch` |
| Old text with CRLF on an LF file | yes | not checked | yes | no |
| Result says that it was not exact | no | yes | no | - |
| Help on a miss | Closest lines with numbers, or "may already be applied" (`edit.ts:221`) | Diagnosis of the mismatch | none | none |
| Several edits per call | no | yes | yes | no |

- MEASURED: we ran our `edit_text` on 5 synthetic cases. Exact passes. Trailing spaces, a typographic quote, tab against spaces and a CRLF
  in the old text all fail with the same text: "old_string was not found in m.py".
- opencode V2 has three passes only (`matchView`, `edit.ts:182`). The three harnesses agree on this: normalise characters and white space,
  demand one unique match, never guess by similarity.
- We found **no** published number for how much fallback matching helps DeepSeek. The rows above are design, not proof.
- `edit_file` and `apply_patch` are deferred, `write_file` is core (`tools.py:641`, `tool_search.py:72`). So the model sees only the tool that rewrites
  whole files. GUESS: this pushes it to shell edits and full rewrites. None of the three hides its edit tool.

### 2.6 Repair and invalid calls

- **opencode** repairs by schema, only where the schema leaves no doubt (`core/src/plugin/tool-input-repair.ts`): text to number or boolean, JSON text to
  object or array, single value to list, `null` and `{}` for optional fields removed, extra fields removed from closed objects. It maps `bash` to
  `shell` and `cwd` to `workdir`, runs the call, and adds a `<tool-repair>` note: call it right next time. Broken JSON is not repaired. The error goes back.
- Its error text has the field, the problem, the sent arguments and "Update the arguments and call the tool again." (`tool/runtime.ts:189`).
- **Crush** repairs broken JSON and maps names from other agents (`agent/tool_repair.go`). If a reply is only a tool call written as text, it sends one nudge:
  "Your last reply wrote a tool call as plain text, so nothing ran. Make the tool call itself, then continue the task." It accepts `finish_reason: stop` next to complete tool calls.
- **pi** escapes raw control characters and bad backslashes in JSON strings, then validates with type coercion (`ai/src/utils/json-parse.ts:33`). It never runs a call from a
  reply cut at the token limit. The model is told to send it again (`agent/src/agent-loop.ts:503`).
- **Ours**: scalar, array and object text, enum case, near names, and since today a list of fields. Missing: `null` or `{}` for optional fields, single value to list, aliases, the note.
  Report 17 counted 0 unknown tools and 0 broken JSON on 1017, so aliases and JSON repair are low value for us. Report 17 has 44 empty `widget` objects. No repair can fix that; the schema must change.

### 2.7 Loop, stop, compaction, subagents, LSP, undo

| Point | opencode V2 | Crush | pi | Ours |
|---|---|---|---|---|
| Same call again | **Nothing.** V1's `doom_loop` is gone in V2 (`permissions.mdx:143`) | Stops the turn: the same step (call + result) more than 5 times in 10 steps | nothing found | Advice at 3, 5, 8 (`loop.py:524`), no stop |
| Reply hits the token limit | "Do not apologize, recap, or repeat yourself. Break the remaining work into smaller pieces.", max 2 times | not checked | Tool calls fail with a clear text | Without any output the run ends as finished (`loop.py:1591`); see report 16 |
| Empty reply | Asks again, max 2 times | not checked | not checked | Retry exists |
| Step limit | Last step without tools: "Reply with what you did, what's left, and what to do next." | Optional | none | Yes, note at the limit |
| Compaction starts at | 85 % of the window | Reserve 20 k, or 20 % of small windows | Window - 16 k | 30 % / 50 % ladder |
| Kept as it is | 15 k tokens | 15 % of the window, max half of the text | 20 k | max 10 k |
| Summary size | At least 32 k output if there is room | max 8,192 | Model limit | **512 tokens** (`backend.py:988`) |
| Subagents | Background, by session id, follow-up possible | Background tools, reports wake the parent | Extension only | Yes |
| LSP after an edit | **Removed in V2**, only a TODO | Diagnostics in the result of `edit` and `write` | Extension only | None |
| Undo | Git tree before and after each step, `/undo` + `/redo` | File history | Session tree | Checkpoints, DONE |

- opencode writes the summary **in the background**, 60 k tokens before the limit, on the cached prefix (`compaction.ts:159`). We have a background summary too. The 512-token cap is our problem.
- Crush users found a trap: with thinking on, reasoning ate the 8,192 tokens of the summary. 57 of 71 checkpoints were cut, 10 had no text. With thinking off the
  test request was complete (MEASURED by a user on GLM 5.4, issue 4657, PR 4665, both open). If we raise our cap, keep thinking off for the summary.
- Crush has an open issue for errors that repeat with **changed** arguments (2856). None of the three solves that.
- LSP: one harness dropped it, one hides the LSP tools, and we found no measurement for DeepSeek. This lowers the value of idea O4 in `HERMES_AND_OTHER_AGENTS.md`.

### 2.8 Extension systems

- **pi**: TypeScript modules with about 30 events. Useful patterns: `tool_result` can change a result, `context` can change the messages, `before_provider_request` sees the
  payload. oppi shows the value: a new tool set in one file, no fork, so an A/B test is cheap.
- **opencode**: plugins with hooks before and after each tool, on context, compaction and retry. Its own prompts and the repair are plugins.
- **Crush**: Claude Code style hooks (`PreToolUse`, `PostToolUse`, `PostToolUseFailure`), plugins, custom shell tools.
- For us: `agents_hooks.py` exists. A switch for "tool set A or B" in `agents/bench` would bring more than a plugin system.

## 3. What to copy

"Us" files are under `agents/runtime/src/chuk_agents_runtime/` if no path is given.

| Idea | Source | Our file | Status today | Expected effect on DeepSeek | Effort | Prio | Licence |
|---|---|---|---|---|---|---|---|
| Declare `edit_file` always; let `apply_patch` stay hidden | All three | `tools.py:641`, `tool_search.py:72` | Hidden | Fewer whole-file rewrites. About 200 tokens more | S | **P1** | idea |
| Edit result shows the changed lines (max 3,000 characters) | `oppi.ts` `editTool` | `file_edit.py` `edit_file` | Diff goes to the app only | Fewer re-reads (15-27 % to 9-12 %, their data) | S | **P1** | Apache-2.0 |
| Shell output: 12,000 characters, 1/3 head, 2/3 tail, line ends, `grep` hint | `oppi.ts` `truncateMiddle` | `tool_spill.py:42` | 4,096 + 1,024 | The error at the end stays visible | S | **P1** | Apache-2.0 |
| Remove "Do one step at a time" | our own fault; report 01 agrees | `prompt.py:48` and `_ROUNDS_ANCHOR` (`:344`) | Contradicts "Call independent tools in the same round" | More parallel calls, clearer rule | S | **P1** | own |
| Define `description` in `run_command`, or drop it from `required`; test all schemas for this | Crush guide: pin `required` with a test | `tools.py:100` | Fault, sent on each call (also in reports 06, 16) | Valid schema; needed for strict mode | S | **P1** | idea |
| `read_file` says "numbered lines", but the result has none | opencode `read.ts` | `tools.py:126` | Wrong text | Say the truth, or add numbers and tell `edit_file` about them | S | P2 | MIT |
| Three match passes + closest lines on a miss + "may already be applied" | opencode `edit.ts:40-260` | `file_edit.py:467`; passes exist in `file_patch.py` | Missing | Repairs a miss in one step. Effect not measured | S-M | **P1** | MIT |
| Several edits in one call (`edits[]`, all or nothing) | pi `edit.ts`, oppi | `file_edit.py` | Missing | Fewer rounds | M | P2 | MIT / Apache |
| Stop after the same call **and** result more than 5 times in 10 steps | Crush `loop_detection.go` | `loop.py:524` | Advice only; report 17 saw 17 in a row | Ends hopeless loops, saves money | S | **P1** | **idea only** |
| Continue after a reply cut at the limit, max 2 times | opencode `llm.ts:51`, pi `agent-loop.ts:503` | `loop.py:1591` | Run ends | Long answers do not end half done | S | P1 | MIT |
| Send `reasoning_content: ""` for a turn without reasoning | opencode, pi | `pai/model.py`, `api_server` | Not checked on the wire | Avoids a 400 on strict hosts | S | P2 | MIT |
| Late rules as `role: system` on hosts that keep them in place | opencode, pi | `loop.py` context rows | User role | The model does not take our notes for the user's words. Effect not measured | M | P3 | MIT |
| Drop `null` / `{}` of optional fields; one value to list; `<tool-repair>` note | opencode `tool-input-repair.ts` | `registry.py:540` | Part | Small: 1017 rarely fails here | S | P3 | MIT |
| "Did you mean" for a missing path | opencode `read.ts:287` | `file_edit.py` `read_window` | Bare error | One round less per miss; 25 path errors in report 17 were shell calls | S | P3 | MIT |
| Keep only the text after the last `\r` | `oppi.ts` | `sandbox/.../shell_channel.py:344` | Makes one line per step | Less noise from downloads and builds | S | P2 | Apache-2.0 |
| Budget test for tool size | Crush `tool_footprint_test.go` | `agents/runtime/tests` | None; 4.3 k to 5.3 k in 5 weeks | Stops slow growth | S | P2 | **idea only** |
| Hide tools that nobody calls | Crush opt-in list; report 17 | `tool_search.py:72` | 2.1 k tokens unused | Shorter first call, small money | S | P2 | idea |
| Tool-set A/B on our own tasks | oppi, pi evals | `agents/bench` | None | Lets us test every row above on 1214 | M | **P1** | idea |

Do **not** copy: bash-only, a pi-size prompt, LSP tools (2.2, 2.7). Code mode as the only door is still an experiment at opencode, without numbers.

Crush licence: FSL-1.1-MIT forbids a commercial product that is a substitute or offers "the same or substantially similar functionality". Each version becomes MIT later. Our product is close enough that
we should not copy code. This is our reading, not legal advice.

## 4. Open questions

- No source measures any of these harnesses on **1214** in a way we can use. All board numbers carry a different version of the weights.
- No clean ablation separates "shorter prompt" from "better tools" in oppi. It changed both. Our reading (tools matter more) rests on pi being as small and no better than bash only. GUESS.
- Which single oppi change helps is unknown. The A/B in the last row can answer it for us.
- We did not learn why Crush is last on V4.1 Flash. Candidates: its reply rule "under 4 lines", its cap, its reasoning passback. All GUESS.
- We did not read `fantasy`, the library that builds the requests of Crush.
- We did not check which effort pi and opencode send to DeepSeek when the user sets none.
- Our 6.7 k is an offline build without MCP and app tools. The number for one real first request on 1214 is still open.
- The Artificial Analysis pages for opencode, pi and DeepSeek Harness gave no text to our reader.

## Sources

Board: <https://huggingface.co/spaces/joelniklaus/harness-leaderboard> (README, CHANGELOG), results bucket above. Freehand: <https://arxiv.org/abs/2612.02442>.
Cost study: <https://arxiv.org/abs/2612.11850>. oppi: <https://github.com/huggingface/oppi>. pi: <https://github.com/earendil-works/pi> (was `badlogic/pi-mono`).
opencode: <https://github.com/sst/opencode>. Crush: <https://github.com/charmbracelet/crush>, PR 4625, 4629, 4645, 4665, issues 2856, 4657.
All read on 2026-12-23. Local reports: 01, 16, 17, 18 in this folder.
