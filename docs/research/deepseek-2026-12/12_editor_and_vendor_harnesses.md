# 12: Editor agents, vendor harnesses and edit formats

Date: 2026-12-23. `RT` = `agents/runtime/src/chuk_agents_runtime`. "1214" = DeepSeek V4.1 Flash 1214.
Section 7 lists the repositories and commits.

## 1. Result

1. **Edit format for 1214: search/replace with flat fields.** Patch is the second choice. Do not use line numbers, hash anchors or own markers.
2. V4 Flash writes a good first edit in 84 % of the runs with search/replace and in 25 % with patch. But with a free choice it takes patch in 64 %.
   So the tool set must make the choice, not the model. Our schema text sends the model to `apply_patch`.
3. Our `edit_file` is hidden and matches only exact text. Its "not found" error has no hint. Only Kimi Code and Cline also have no fuzzy step, and Kimi says what to do next.
4. Our `apply_patch` parser refuses 27 of 64 first patches that V4 Flash really wrote. All 27 have no `*** Begin Patch` line.
5. The best code to copy is the edit matcher of pi (MIT, used by MiniMax Code) with the error text of aider.
6. Our repeat reminder is the old text of Kimi CLI. Moonshot replaced it in July. Qwen removed all call-pattern guards, because hard stops killed good runs.
7. Z.ai measured the cure for output loops: drop the reply and send the same request again. The model loops again in 2 to 4 %, against about 33 % when it continues.
8. MiniMax measured V4.1 Flash 1017 in its harness. Tool deferral, compact page text and browser programs help. JSON argument repair does not.

## 2. Edit formats: the numbers

### 2.1 DeepSeek, by format

| Model | Test | Search/replace | Patch | Line numbers | Other | Source |
|---|---|---|---|---|---|---|
| **1214** | Our report 19, 15 edits, one try | 15/15 exact | 15/15 exact | 12/15 exact, wrong ones silent | whole file 4/4, 8 times the output tokens | `19_live_browser_and_edit_tests.md`, MEASURED |
| V4 Flash (id `deepseek-v4-flash`, Sep 2026) | 82 small Python tasks, first edit accepted | 0.84 | 0.25 | 0.90 | free choice of the three: 0.41 | [S1], MEASURED |
| V4 Flash, same runs | Tasks solved | 0.732 | 0.683 | 0.659 | p = 0.21, no proven difference | [S1], MEASURED |
| V4 Flash 0731, local | One user's logs | 0 failures in 1,349 calls | | | own marker format: 204 of 832 failed (24.5 %) | [S2], REPORTED with counts |
| V3.2 | 180 tasks, 3 runs | best of three | 3.3 points lower | | line hashes: 8.3 points lower, 20 % more tokens | [S3], MEASURED by the author of the hash format |
| V4 Pro | Own work, no protocol | | | | line hashes: half the retries, 30-40 % less output | [S4], REPORTED |
| V3.2-Exp chat / reasoner | aider polyglot, 225 tasks | 98.2 / 97.3 % well formed | | | | aider `polyglot_leaderboard.yml`, 2025-10-03, MEASURED |
| V3-0324 / V3 | aider polyglot | 99.6 / 98.7 % | | | | same file, MEASURED |
| R1-0528 / R1 | aider polyglot | 94.6 / 96.9 % | | | | same file, MEASURED |

- **Gap:** aider has no run of V4 or V4.1, and no whole-file or udiff run for any DeepSeek from V3 on. Its last commit is of 2026-05-22.
- The only aider pair "whole file against search/replace" on one model is Qwen3 (2025-04-30): 235B 65.3 against 61.3 % solved, 32B 45.8 against 41.3 %. Whole file is safe but long.
- Report 19 shows that whole file costs 8 times the output tokens on 1214 (3,569 against 440 for the same 4 cases).
- aider, 2024-08-15, DeepSeek Coder V2 0724: code inside JSON arguments solved 49 to 53 %, code in Markdown 59 to 62 % (`code-in-json.yml`).
  This is an old model. Report 18 finds that 1214 keeps hard characters in 43 of 45 string arguments, so do not design for this effect.
- V3.2 is the last of 16 models in the table of [S3], and the only one that lost with line hashes against both other formats. oh-my-pi routes V4 Flash away from them because it "miscounts anchors" [S2].
  One user of V4 Flash saw no failure with them (2026-09-09, same issue).

### 2.2 What goes wrong when DeepSeek writes an edit

I read the 328 public run logs of V4 Flash from [S1] and counted the errors. MEASURED, by me, on their data.

| Error in the first edit call | Search/replace arm (77 calls) | Patch arm (77 calls) |
|---|---|---|
| Accepted | 65 | 27 |
| Text does not match the file | **1** | 0 |
| Nested array sent as a JSON **string** (`files: "[{…}]"`) | **9** | 0 |
| Two argument forms mixed in one call | 0 | 33 |
| Patch without `*** Begin Patch` / `*** End Patch` | 0 | 13 |
| Wrong or missing file revision | 1 | 3 |
| Other | 1 | 1 |

- With search/replace the match is not the problem. The **nested schema** is. Nine of twelve failures are an array in quotes.
  Our `edit_file` has flat fields, so it does not have this problem. Do not add a nested `edits[]` without a repair for strings.
- The patch tool of [S1] also asked for file revisions, and it had other argument forms beside `patch`. This makes patch look worse than it is.
  The Codex reference tool would accept 55 % of the first patches, not 25 % (`paper/out/ref_patch_compat.txt`).
- I gave the first patch text of 64 runs to our `parse_patch`: 37 parse, **27 fail**, all with "Expected '*** Begin Patch'".
  Most of them start directly with `@@` and have no file name. A few are normal `git diff` text (`--- a`, `+++ b`, `@@ -26,3 +26,22 @@`).
- I also tested our `apply_hunks`: a header with line numbers (`@@ -5,2 +5,2 @@`) inside a good envelope fails.
  We search for the numbers as a text line (`HunkFailure(stage='context', pattern=['-5,2 +5,2 @@'])`).
- A rejected first edit makes the task 1.36 times as expensive and 1.28 times as long in output tokens (V4 Flash, `failed_first_edit.csv`, [S1]).
- With patch, V4 Flash fell back to a whole-file write in 67 % of the runs, with search/replace in 6 % [S1].
- Advice text in the tool ("use form X when …") raised first-edit acceptance only from 0.41 to 0.48 and cost output [S1].

### 2.3 Recommendation for 1214

1. `edit_file` always visible. `write_file` for new files and full rewrites. The prompt names both. (Report 16, A5, has the prompt line.)
2. Remove "For several edits in different places … use apply_patch" from `EDIT_FILE_SCHEMA`. V4 Flash already likes patch too much.
3. Keep `apply_patch` hidden, and make its parser lenient (section 5). It is good for three changes in one file (report 19: 144 against 251 output tokens).
4. No line-number tool. Of 100 large line-range edits in [S1], 1 was rejected and 20 broke the file without an error (other models).
   GUESS: "point with numbers and quote the first and the last line" [S1] can be good for long blocks. DeepSeek was not in that test.

This is certain for V4 Flash and for small clean cases on 1214. Long files and long sessions on 1214 are not measured.

## 3. How the harnesses match an edit, and what they answer

| Harness | Match steps after "exact" | Error "not found" | Error "many" |
|---|---|---|---|
| **Ours** `RT/file_edit.py::edit_text` | none | `old_string was not found in X` | count, "more specific … or replace_all" |
| pi / MiniMax Code `edit-diff.ts` | NFKC, spaces at line end, quotes, dashes, special spaces; two guards; line-number prefixes | "may have changed … use the read tool" | count **and line numbers** of the first 3 |
| ZCode `edit-matchers.ts` | quotes, line-number prefix, `\n` `\t`, `\uXXXX`, trimmed lines, common indent, first + last line with 80 % similar middle | repeats the text | count |
| Qwen Code `editHelper.ts` | quotes, dashes, spaces, line end, `\uXXXX` | "Ensure you're not escaping content incorrectly" | count |
| Kilo / opencode `edit.ts` | 8 steps, size guard | "must match exactly, including whitespace" | short |
| Roo `multi-search-replace.ts` | similarity with a threshold, indent repair | **best match, percent, numbered lines** | - |
| aider `editblock_coder.py` | leading spaces, `...` parts | **"Did you mean … these actual lines"** | - |
| Kimi Code `editService.ts` | none | "may be out of date … Read Tool" | count, both ways out |
| Cline `editor.ts` | none | `text not found in X` | short |

I ran our `edit_text` on eight small variants of one file. Only the exact one works. A space at the line end, a curly quote, a lost indent, line numbers from `cat -n`,
`\n` as two characters and `&quot;` all give the bare "not found". MEASURED.

**Which steps are safe?** Copy the pi steps and its two guards. They change only the place that matches, never other bytes:

- *Fidelity guard:* the found part, normalized again, must be equal to the normalized `old_string`. If not: "not found".
- *Size guard:* refuse a match with `max(old+3, old*2)` lines or more.
- Do not copy the similarity steps. The sparse-edit format of oh-my-pi replaced "the closest block" and answered "Successfully edited".
  It deleted function headers and the model did not see it [S2]. For a weak match, give the lines back and change nothing.

MiniMax improved its edit tool in this way: pass rate 0.925 to 0.978 on 93 tasks (model M4, [S5] section 6.3, MEASURED).

**Stale file.** Our guard refuses each edit after the file changed, also after a formatter. Qwen Code applies it when `old_string` fits exactly one time in the new text, and sends the
new lines back (`docs/design/2026-11-15-edit-stale-recovery.md`). A full overwrite stays refused. It saves one read. No numbers.

**After a good edit.** Cline returns a small diff (200 lines), Qwen returns up to 8,000 characters of the new region after a recovered edit. ZCode adds
"(file state is current in your context — no need to Read it back)". We return one sentence without that hint, and our prompt says "read it back".

## 4. What the vendor harnesses do for a Flash-class model

### 4.1 MiniMax Code: the only vendor numbers for DeepSeek V4.1 Flash

Report arXiv 2612.13801 [S5], runtime 0.8.0, tables 7 and 14, model `DeepSeek-V4.1-Flash-1017`. MEASURED by the vendor.

| Mechanism | Effect on 1017 | We have it? |
|---|---|---|
| Hide 162 MCP tools behind a search, 2,000-token catalogue in the prompt | pass 83.0 to 91.0 %, weighted cost -41 % | Yes, but no catalogue of the MCP tools, only server names |
| Fix the tool list until the next compaction | same tool list 0 to 100 %, uncached input -96 %, pass rate equal | Found tools are added at the end (`RT/pai/tools.py`) |
| JSON argument repair | errors 0.45 to 0.51 %: **no gain** | We repair top-level types only. Low value |
| Compact page text, one line for each element, with link targets | tokens x 0.69, 96 of 120 passes (full view: 100, no proven difference) | Missing, see report 19 |
| The same + browser programs (Playwright-like script) | tokens x 0.43, requests x 0.62, **101 of 120 passes** | Missing for the browser |

- The program is one `run_script` call with loops and reads. Only the return value goes into the history. Small steps inside a normal code tool did not help, because the
  element references expire. Contract and three examples: `packages/agent-tools/src/desktop/local-browser-program.ts` (MIT).
  Report 15 and 14 study the browser. I name it here because it is the largest measured gain on this model family.
- Start compaction at 60 % in the background and give a search over the old text: cost -26 %, score 0.47 to 0.65. Without the search the score stays at 0.47 (M3.1 Flash, table 6).
  We have `transcript/` and the note in the prompt.
- Eight harnesses with one model (M4): the best six are between 56.87 and 58.18 %, but use 20.7 to 48.2 million tokens for a task.
  The public Harness Leaderboard says the same for DeepSeek-V4.1-Flash: 12 of 20 harnesses share the first place, 61.5 to 71.0 % [S6].
  Two runs of the same harness differ in 23.5 % of the tasks, two harnesses in 25.8 %. So a small test of ours can not show a gain of a few points.
- The same board shows what does hurt an open model: reasoning not sent back (OpenClaw 29.6 to 42.7 after the fix), and an output limit of 8,192 tokens [S6]. We send reasoning back.

### 4.2 Loops

| Harness | What it counts | What it does |
|---|---|---|
| **Ours** | equal calls in a row: 3, 5, 8 | note only |
| Kimi Code | equal calls in a row: 3, 5, 8, 12 | new text; at 13 it stops the turn |
| MiniMax Code | six signals, also "same error family" and A-B-A-B | one note for each turn, at 3 |
| ZCode | 3 in a row; and **same call + same result, 2 times in the last 10 rounds** | note, max 3 for each turn; poll tools are exempt |
| Cline / Kilo | 5 in a row / 3 equal argument errors | stop |
| Qwen Code | nothing since 2026-11-25; from December only "no new lines in 6 rounds" | note, then compaction, then one answer without tools |

- **A hard stop is harmful.** Qwen: 31 of 50 sampled failed trials ended on its loop guard. In another harness the model repeated a wrong edit 102 times and then worked on for 116 calls
  (`docs/design/2026-11-25-remove-loop-detection.md`). Our choice "advice only" is right. The same text says: "No measurement shows that reminders hurt."
- Our two reminder texts are the old Kimi texts, copied through DeepSeek Harness. Kimi changed them in 0.24.0 (2026-07-14): "redirect the agent toward a different action instead of
  prohibiting the call". No numbers. Report 17 shows that our notes did not stop a chain of 17 equal calls.
- Any other call in between resets our counter. The ZCode rule finds this case one round earlier.

**Loops inside one reply** (reasoning or text repeats until the limit). Report 05 shows this for V4.1. We have no detector.

- ZCode: for each stream, compress the last 4,000 characters, check each 256 characters, ratio below 0.08 = loop. Drop the reply, send the same request again, at most 2 times.
  Z.ai: 298 of 300 bad sessions found, no false alarm in 3,642 good ones. After the repeat 2 to 4 % loop again; continuing from before the loop: about one third.
  (`docs/design/v2/loop/model-anomaly-fallbacks.md`, `core/src/runtime/helpers/repetition-loop.ts`. MEASURED by the vendor on GLM-5.x. They say: test again for another model.)
- I tested the rule offline. One repeated phrase: 0.005 to 0.013, found. Six short phrases in **random order** ("OK. Now. Go."): 0.112, **not found**. A repeated part of 600 characters: 0.102, not found.
  210 source and text files of our repo: lowest value 0.178. Generated HTML rows 0.046 and a JSON list 0.079 are **false alarms**.
  So: use it for reasoning and text only, not for tool arguments, and raise the limit to about 0.12. Tune it on real 1214 loops.

### 4.3 Broken, cut and empty replies

| Case | Vendor answer | Ours |
|---|---|---|
| Arguments are not JSON | Kimi (since 2.9.1) and ZCode do not repair and do not run. They send the parse error and the first characters back | Core tool: the parser error, good. **Hidden tool** (`edit_file`, `apply_patch`): the loop runs it with `{}`, so the error names missing fields. Code read, not run: `RT/loop.py::_write_tool_row` + `RT/pai/convert.py::_call_args` |
| Cut by the output limit in reasoning | MiniMax and Cline: keep it, ask to go on, max 3. ZCode and Qwen the same for text | run ends (`loop.py`, `finish_reason` `length`) |
| Cut inside a write call | Qwen rejects the write and asks for parts. In #16417 a DeepSeek host cut near 3,000 tokens with a limit of 64,000 | see report 02 |
| Only thinking, or nothing | Kimi: error, new request (up to 10 tries for a step). Ours: one nudge | one nudge |
| Tool markup as text (DSML) | Qwen: tag leak is a retry; `core/xml-tool-call-fallback.ts` reads `<invoke>` | nothing knows DSML (reports 02 and 05) |

- A turn **without tools** makes V4.1 Flash write DSML as text: cq-toolkit #483 (2026-10-26). After the fix, which also kept the tools fixed for the session, 9 of 10 good and no DSML.
  Our last step removes the tools (`_wrap_up`, `state.last_step`). oh-my-pi #15178: 37 leaked turns against 2,356 good calls in one session of V4.1 Flash.
- ZCode explains why `{}` is wrong: the model then adds fields and does not correct the escape.

### 4.4 "Next speaker", effort, prompts, subagents, time travel

- **Next-speaker check:** Qwen has it from Gemini CLI, but it is off by default (`config.ts:3711`). Kimi, MiniMax and ZCode end the turn when no tool call comes. Roo sent an error for each
  answer without a tool. Do not build one. ZCode uses a prompt section "Finishing work" in its place.
- **Effort for DeepSeek:** Qwen (`core/deepseek-reasoning.ts`), ZCode (`config/provider/zcode-builtin.json`) and Kilo offer `low`, `high`, `max`; Qwen uses `high` by default and maps `medium` to `high`.
  Kilo sets `top_p` 0.95 for V4 Flash. None of them names 1214.
- **Prompts for each model:** none has a DeepSeek prompt. Kilo has files for ten other families. Cline removed its variants: only GPT and Codex get `apply_patch`, all others `editor` (search/replace).
- **Subagents:** Kimi forbids them without an order of the user. MiniMax pairs an M4 coordinator with 1017 workers: 72 to 77 % lower cost than M4 alone (list prices), but it does not claim equal quality.
- **Compaction:** Kimi 85 % of the window, Cline 90 %, Qwen and ZCode window minus reserve minus 13,000 tokens. Kimi asks for a forward plan and marks unverified claims as unverified. See report 20.
- **Time travel:** the D-Mail tool of Kimi CLI (fold recent steps into one note to the past) was off in the default agent and is not in Kimi Code. Do not build it.
- **Browser in editor agents:** Roo removed it (PR #11392). Kilo opens a panel for the user. Nothing to copy.
- **DeepSeek notes in change logs:** Cline 2024/25 for V3: HTML entities escaped in edits, and failed edits after auto-format. Roo decodes entities for each model that is not Claude (`WriteToFileTool.ts:84`).

## 5. What to copy

Status checked 2026-12-23. Parts of `registry.py` change today under CHAT-424 (missing and unknown fields now get a good error).

| # | Idea | Source | Our file | Status today | Expected effect on DeepSeek | Effort | Prio | Licence |
|---|---|---|---|---|---|---|---|---|
| 1 | `edit_file` always declared; prompt and schema send changes to it; delete the line that sends several edits to `apply_patch` | [S1], Cline routing, reports 16 and 19 | `RT/tools.py`, `RT/prompt.py` | hidden; prompt says `write_file` | 84 against 25 % first edits (V4 Flash); 8 times less output than whole file (1214) | S | P1 | own |
| 2 | Matcher: exact, then pi normalization with fidelity and size guard | pi `edit-diff.ts` in MiniMax Code | `RT/file_edit.py::edit_text` | exact only | fewer second tries; small on clean files, more in long sessions | S-M | P1 | MIT |
| 3 | Error "not found" with the closest numbered lines and the next step; "many" with line numbers; "already applied" case | aider, Roo, pi | same | bare text | the model repairs in one call (report 18, 3.6) | S | P1 | Apache-2.0, MIT |
| 4 | Loop detector for reasoning and text: drop, same request again, max 2, then the fallback model | ZCode `repetition-loop.ts` | `RT/pai/events.py`, `RT/loop.py` | missing | ends dead runs after 4,000 characters, not at the limit | M | P1 | Apache-2.0 |
| 5 | Lenient `apply_patch`: add a missing envelope, accept `git diff` headers, ignore `@@ -a,b +c,d @@` numbers, clear error when the file name is missing; refuse a hunk that fits several places (report 19) | own test on the logs of [S1] | `RT/file_patch.py` | 27 of 64 refused | patch becomes usable when the model takes it | S-M | P2 | own |
| 6 | Same call + same result in the last 10 rounds: note at the first repeat; exempt poll tools; do not reset on other calls | ZCode `model-anomaly.ts` | `RT/loop.py::_track_call` | consecutive only | earlier way out | S | P2 | Apache-2.0 |
| 7 | New reminder texts (section 6) | Kimi Code 0.24.0 | `RT/loop.py` `REPEAT_*` | old Kimi text | unknown, no numbers | S | P2 | MIT |
| 8 | "Same error family" 3 times: note | MiniMax `runaway-guard` | same | missing | for changing arguments with one cause | S-M | P2 | MIT |
| 9 | Broken JSON for a hidden tool: send the parse error, never run with `{}` | ZCode, Kimi Code | `RT/loop.py::_write_tool_row` | wrong error | right repair; a tool without required fields does not run by accident | S | P2 | idea |
| 10 | Output limit reached without text: continue, max 3, two texts | MiniMax `output-limit.ts` | `RT/loop.py` | run ends | saves runs with long thinking | S-M | P2 | MIT |
| 11 | Edit on a changed file when `old_string` fits exactly once; return the new lines | Qwen Code | `RT/file_edit.py::EditGuard` | refused | one round less after a formatter | S | P3 | Apache-2.0 |
| 12 | Result of an edit: "content is current, no need to read it back" + small diff; change the prompt line "read it back" | ZCode, Cline | `RT/file_edit.py`, `RT/prompt.py` | missing | one read less for each edit | S | P3 | Apache-2.0 |
| 13 | Browser programs + compact page text | MiniMax Code | `RT/browser.py`, MCP browser | missing | tokens x 0.43, requests x 0.62 (1017) | L | P2, with reports 14, 15, 19 | MIT |

**Do not build:** JSON argument repair (no gain on 1017), next-speaker check, hard stop on repeats, line-number or hash edits, "closest block" replacement, D-Mail, a DeepSeek prompt file.

**What contradicts our design:** the prompt line "To create or change a file, call the `write_file` tool"; the hidden `edit_file`; the schema line that names `apply_patch` for several edits;
the last step without tools.

## 6. Texts that are worth copying

**Edit, not found** (own text, made from aider `editblock_coder.py`, Roo and pi):

```text
old_string was not found in {path}. Nothing was changed.
The closest lines in the file now are {a}-{b}:
{numbered lines, max 20}
Copy old_string exactly from these lines, without the line numbers, and call edit_file again.
```

If `new_string` is already in the file, add (aider): `Are you sure you need this SEARCH/REPLACE block? The REPLACE lines are already in {path}!`

**Edit, several matches** (pi):

```text
Found {n} occurrences of the text in {path}. Matches start at lines 12, 48, 90, .... The text must be unique. Please provide more context to make it unique.
```

**Optional field sent as null** (Cline `editor.ts`): the model repeats this call, so the text says what to change.

```text
{path} already exists, but `old_text` was null. To edit an existing file, set `old_text` to the exact text in the file that `new_text` should replace (read the file first if needed). … Do not re-send this call unchanged.
```

**Arguments are not JSON** (ZCode `input-validation-model-content.ts`):

```text
InputValidationError: {tool} was called with input that could not be parsed as JSON.
You sent (first {n} of {len} bytes): {preview}
Common causes: unescaped backslashes in file paths (use / or \\), unescaped control characters, or truncated output. Retry with valid JSON.
```

**Write call cut** (Qwen `coreToolScheduler.ts`, `TRUNCATION_EDIT_REJECTION`):

```text
Your previous response was truncated due to max_tokens limit, which produced incomplete file content. The tool call has been rejected to prevent writing truncated content to the file. You MUST split the content into smaller parts: first write_file with a skeleton/partial content, then use edit to add the remaining sections incrementally. Do NOT retry with the same large content.
```

**Thinking cut** (MiniMax `output-limit.ts`, the reasoning stays in the history):

```text
Your previous response hit the output token limit while you were still reasoning, before it produced any text or tool call. That partial reasoning is kept above. Do not start over or repeat it: continue from where it stopped, keep the rest of the reasoning brief, and produce your answer or next tool call well within the output limit. Break the remaining work into smaller steps.
```

**Repeats** (Kimi Code `toolDedupeService.ts`). At 3:

```text
The same tool call has been repeated several times in a row. Before making your next call, write one sentence stating what new information you expect it to produce. Then act on that sentence: if it names something this result does not already give you, choose the action that best provides it; otherwise, continue with the evidence you already have.
```

At 5:

```text
The same tool call has now been issued {n} times in a row. Choose exactly one of the following and state your choice before acting:
(1) Falsification check: run the cheapest test that could conclusively disprove your current approach, if such a test exists.
(2) Missing input: tell the user precisely what information or decision you need to proceed, and ask for it.
(3) Conclude: deliver your best result based on the evidence already gathered, listing anything that remains uncertain.
```

**Same call, same result** (ZCode `model-anomaly.ts`):

```text
You just called {tool} with exactly the same input as an earlier call in this turn, and got exactly the same result.
Repeating it will not change the outcome. If you are deliberately waiting for something to change, that is fine; otherwise, use the existing result and take a different next step.
```

**Same error** (MiniMax `runaway-guard/src/reminder.ts`):

```text
The same tool error family has now occurred {n} times in a row. Do not retry the same route unchanged. Diagnose the cause, change one controlled variable or switch route. Do not infer that the entire task has failed from this signal.
```

**Unknown tool** (ZCode): `Tool names are case-sensitive: call {name} instead.` or `{name} is not among the tools available here. Continue with the tools you have.`
Qwen adds the three nearest names and the case "this is a skill name, not a tool name". Ours says only `unknown tool: edit`.

## 7. Sources

Clones in `_scratch/ext/` (read only, 2026-12-23):

| Repo | Commit, date | Licence |
|---|---|---|
| MoonshotAI/kimi-code | a757dd6, 2026-12-23 | MIT |
| MoonshotAI/kimi-cli (archived) | 9ab1286, 2026-09-22 | Apache-2.0 |
| zai-org/ZCode | 82a618d4, 2026-12-07 | Apache-2.0 |
| MiniMax-AI/minimax-code, Mini-Agent | 83d6ef8, 2026-12-18; d76a4f6, 2026-02-14 | MIT (parts: other notices) |
| QwenLM/qwen-code | 1f87935, 2026-12-23 | Apache-2.0 |
| cline/cline | 9989d14, 2026-12-16 | Apache-2.0 |
| RooCodeInc/Roo-Code (shut down 2026-05-15; its README names the fork ZooCode and Cline; I did not read ZooCode) | b867ec9, 2026-05-15 | Apache-2.0 |
| Kilo-Org/kilocode (opencode fork) | 9f233b0, 2026-12-23 | MIT |
| Aider-AI/aider | 5dc9490, 2026-05-22 | Apache-2.0 |

- [S1] Wan, Liang, Wang, Liu: "Physics of Coding Agents, Part 1: Fit, Not Format at the Edit Interface", preprint 202610.1889. Data and logs: <https://github.com/WanLanglin/fit-not-format-edit-harness> (code Apache-2.0, logs CC BY 4.0). Files `paper/out/main_table.txt`, `menu_numbers.txt`, `support_numbers.txt`, `ref_patch_compat.txt`, `logs/canitedit-deepseek-4arms.tar.gz`. Runs of 2026-09-15.
- [S2] <https://github.com/can1357/oh-my-pi/issues/9717>, 2026-08-25 to 2026-11-25. DSML: <https://github.com/can1357/oh-my-pi/issues/15178>, <https://github.com/camerontaylor/cq-toolkit/issues/483>.
- [S3] <https://blog.can.ac/2026/02/12/the-harness-problem>, 2026-02-12.
- [S4] <https://howardchen.substack.com/p/deepseek-v4-pro-at-5-the-cost-of>, 2026.
- [S5] <https://arxiv.org/abs/2612.13801>, PDF in the MiniMax clone, `docs/MiniMax_Code_Technical_Report.pdf`.
- [S6] Harness Leaderboard v0.1.16 (2026-12-05), read through <https://s5labs.io/resources/insights/harness-leaderboard-coding-agents-open-models/>. The DeepSeek version is not named there. The date fits 1017, not 1214.

## 8. Open questions

1. **No source names 1214** except our own reports. All outside numbers are for V4 Flash or V4.1 Flash 1017.
2. The exact snapshot behind `deepseek-v4-flash` in [S1] is not stated in the files that I read. The host was `open-inference` on OpenRouter. The host can also cause the "array as string" error.
3. Search/replace against patch on 1214 with files over 1,000 lines, in a long session: not measured. Next test: the 89 aider refactor tasks, about 180 runs.
4. The loop detector needs real loop texts of 1214. My limit 0.12 comes from six made-up loops and 210 files.
5. I did not run any harness. "Default on" comes from the code, not from a trace.
6. preprints.org refused both of our page readers. I used the public page and the repository of the authors, not the full PDF.
7. The dsh-tool-edit plugin claims a benchmark of hash lines against the DeepSeek Harness editor. I did not find its numbers.
8. The local test programs are in `_scratch/deepseek-research/12/` (`replay.py`, `cnt.py`, `ours.py`, `ratio.py`, `fp.py`).
