# 04 Benchmarks: measured agent results and the effect of the harness (CHAT-424)

Read on 2026-12-23. Our code: `fef7a74a8` plus the working tree. `RT` = `agents/runtime/src/chuk_agents_runtime`.
Model names: **1214**, **1017**, **0910** (V4.1 Flash, first release), **V4 Flash**, **V4 Pro**.
Marks: MEASURED, DOCUMENTED, REPORTED, GUESS. "Vendor" = DeepSeek measured it.

## 1. Result

1. No test runs 1214 in two harnesses under equal conditions. The nearest one: Terminal-Bench Science is 30.5 without
   compaction (mini-swe-agent) and 46.5 with compaction (Claude Code, vendor). About 41 % of the attempts without it ran out of context.
2. For 0910 and 1017 there are many comparisons. A swap of a complete harness moves the score by 0 to 14 points. On large task sets it is mostly under 3 to 9,
   and the best harness changes from test to test.
3. Single mechanisms move more, and they are cheap: tools on demand +8.0 points, a stage note in tool descriptions
   68 % to 0 % false "done" claims, reminders that ask instead of order +10.9 points.
4. Effort: `low` gives the most per euro on 1214, `high` is the safe default, `max` pays only on very long tasks.
5. Weak points with numbers: false completion, early stop when some results exist, no doubt about wrong inputs, invented facts (64 % against 31 % for Opus 5.6).
6. Our limit of 50 steps is under the mean of 67 to 79 steps that 1214 needs in long coding and terminal tasks.
7. A test of 20 to 45 tasks with one run cannot find a harness effect. Use at least 100 tasks x 3 runs. Section 6 has a plan for about 35 to 60 USD.

## 2. Scores

### 2.1 1214

| Benchmark | Score | Harness | Effort | Who, date | Cost, time per task |
|---|---|---|---|---|---|
| Terminal-Bench 4.1 (66 tasks) | 61.1 (1017: 39.2) | Claude Code | max | vendor, 12-14 [1] | 0.97 h |
| same | 54.0 max, 55.1 high (1017: 28.3) | DeepSeek Harness (DSH) | max, high | Artificial Analysis (AA) [2] | index mean: $0.43 / 19 min / 79 steps; $0.36 / 17 min / 67 steps |
| same | 53.0 max, 52.5 high | mini-swe-agent | max, high | AA [3] | - |
| same | 45.0 +-5.2 (1017: 30.3) | mini-swe-agent | max | Vals [4] | $0.68, 37 min |
| Terminal-Bench Science 0.1 (70) | 46.5 (1017: 11.3) | Claude Code | max | vendor [1] | - |
| same | 30.5 max, 23.3 high | mini-swe-agent, no compaction | max, high | AA [3] | - |
| DeepSWE v1.1 (113) | 82.9 max, 83.2 high, 80.5 low | Claude Code | - | vendor, read from a chart [1] | 0.36, 0.32, 0.24 h |
| FrontierCode-AA 2.0 (132) | 29.5 max, 25.1 high (1017: 20.7) | DSH | - | AA [2] | - |
| SWE-Atlas-QnA (124) | 63.4 max, 59.4 high (1017: 61.6) | DSH | - | AA [2] | - |
| SWE-sweep | 13.1 (1017: 4.9) | Claude Code | max | vendor [1] | - |
| OSWorld V2.1, 82 offline tasks | 83.3 (1017: 74.9) | not stated | max | vendor [1] | - |
| AutomationBench-AA, partial score | 75.8 max, 74.4 high | AA harness | - | AA [3] | - |
| Bug Hunt Bench, 105 bugs | 49.0 max, 47.3 high, 46.3 low | DSH 0.3.0-rc.2 | - | P. Huryn, 12-14, 3 runs each [5] | section 4 |
| Vals Index | 61.5 +-1.3, rank 17 of 41 | mixed | max | Vals [4] | $0.87, 38 min |
| CyberPlayground (178) | 52.9 (0910 / 1017 row: 45.5) | Claude Code | max | authors, model card [1] | - |

All MEASURED. Notes:

- The same benchmark gives 45, 53, 54, 55 and 61. The two runs with the same harness (45 and 53) are 8 points apart.
  So 61 against 54 is no proof for Claude Code.
- Vals and AA run three attempts per task. 66 tasks x 3 still give an error of about 5 points.

### 2.2 Older models

| Model | Result | Source |
|---|---|---|
| 1017 | TB 4.0 42.3 (Claude Code), DeepSWE 77.0 (mini-SWE), AutomationBench 60.5, Agents' Last Exam 35.4 | vendor card [6] |
| 0910 | TB 2.1 90.6, TB 3.0 30.0, TB 4.0 31.2, DeepSWE 74.2, AutomationBench 54.8 | vendor paper [7] |
| V4 Flash | TB 2.1 82.7, TB 4.0 7.0, DeepSWE 54.4, AutomationBench 37.7 | vendor paper [7] |
| V4 Pro | TB 2.1 87.9, TB 4.0 12.4, DeepSWE 62.7, AutomationBench 43.2 | vendor paper [7] |
| 1017 | InSite-Bench (search inside 145 sites) EM 76.43, best of 15 models, 8 min per task | [8] |
| 1017 | BrowseComp, full set: 88.3 with an evolved search harness | [9] |
| 1017 | WebArena Verified, 60 tasks x 2: 100 of 120 | [10] |
| V4 Flash preview | tau3-bench: airline 80.8, retail 89.1, telecom 98.3, banking 26.7. Toolathlon 47.8 | REPORTED, aggregators |
| V4 (Pro) preview | MCP-Atlas 73.6, Toolathlon 51.8 | REPORTED, <https://huggingface.co/blog/deepseekv4> |

**Gaps.** I found no score for 1214 on tau-bench, BFCL, MCP-Atlas, MCPMark, Toolathlon, GAIA, BrowseComp or WebArena.
I found no independent OSWorld result for it. The live table of tbench.ai did not load.

## 3. Same DeepSeek model, different harness

### 3.1 Complete harnesses

| Model | Test | Results | What it says |
|---|---|---|---|
| 0910, max | DeepSWE v1.1, 8 runs per task, vendor [7] | mini-SWE 74.2, DSH Minimal 72.6, DSH Standard 70.5, Claude Code 69.8, DSH PTC 67.6, Pi 66.2, Codex 65.6, OpenCode 65.5 | One bash tool wins. 8.7 points spread |
| 0910, max | TB 2.1, 3 runs, vendor [7] | DSH Minimal 90.6, mini-SWE 90.3, Claude Code 88.0, Pi 86.1, DSH Standard and PTC 85.8, OpenCode 85.0, Codex 84.1 | Same: 1 tool beats 26 tools by 4.8 |
| 0910 | SWE-bench Verified, 445 tasks, 2 runs, offline [11] | OpenCode 82.9 / 84.3, Claude Code 82.7 / 84.0, mini-SWE 82.7 / 80.9 | No pair differs by more than 3.2. A swap flips 7 to 8 % of tasks, a rerun 6 to 8 % |
| 0910 | the 45 hardest of them, 2 runs [11] | OpenCode 27 / 27, Claude Code 24 / 23, mini-SWE 21 / 20 | OpenCode +14 points [7, 23] over mini-SWE |
| 0910 | SpreadsheetBench 400, DABstep 150, 2 runs [11] | 87.0 to 88.8 and 71.3 to 76.0 | No difference. The order changes between runs |
| V4.1 Flash | TB 4, 63 tasks, 5 rounds [12] | DSH 28.9 +-7.3, "Freehand" 23.8 | Bash-only with self-made memory is **worse** here (+5.1 for DSH). It is better on Opus 5.5 and GPT-6 Astra |
| 1017, high | Bug Hunt Bench, 5 runs each [5] | Pi 40.4, Grok Build 40.4, DSH 39.2, OpenCode 2.0 38.6, OpenCode 36.6, Claude Code 36.4, Codex 33.2, Hermes 32.0, Kilo 31.8 | Pi: best and cheapest ($0.64). SD of one row: 2 to 6 |
| 1017, max | same, 5 to 7 runs | DSH 42.7 ($1.84), Pi 42.2 ($0.83), Claude Code 39.1 ($1.01), OpenCode 37.6 ($0.96) | Pi over OpenCode p = 0.008. Pi over Claude Code p = 0.21 (my exact test on the raw file) |
| 1017 | BrowseComp100 [9] | evolved 92, DSH 87, Pi 86, Codex 85, MiroFlow 77, Agents-A1 76, Claude Code 75 | 12 points between general harnesses |
| 1017 | InSite-Bench, 400 tasks [8] | Claude Code 76.0, OpenCode 74.0, Codex 73.8, Pi 72.8 (high, others max) | Small. DeepSeek reacts less than GPT-6.1 Sol (12 points) |
| 1017, high | kw-bench, one task, two hours, one run [13] | OpenCode 0.54, micro-cc 0.53, Claude Code 0.00, Codex 0.00 | Case study, see 3.3 |
| V4 Flash | Harness-Bench, 274 office and code tasks, 1 run [14] | Codex 68.3, Hermes 67.4, OpenClaw 66.8, OpenCode 66.2, Goose 65.9, Claude Code 64.8, Nanobot 60.9 | Nanobot loses to its own compaction, see 3.3 |
| V4 Pro | same | Codex 69.5, OpenCode 69.0, Claude Code 68.7, Hermes 67.3, Goose 66.0, Nanobot 64.9, OpenClaw 64.4 | Another order than V4 Flash |

All MEASURED. For scale, **other models**: AA ran GLM-5.3-Flash (max) in 14 harnesses. The index goes from 27.8 (Codex) to
38.9 (Claude Code), the cost from $0.38 to $0.80, the time from 42 to 119 minutes [2]. DSH is in the middle (37.4).
MiniMax M4 in 8 harnesses: the top six are 1.3 points apart, tokens differ by a factor of 2.8 [10].

**Reading.** "Which harness is best for DeepSeek" has no stable answer. DSH and Pi are never bad. Codex is often last with this model.
Copy mechanisms, not a harness.

### 3.2 One mechanism changed, same DeepSeek model

This is the most useful evidence.

| # | Mechanism | Model, test | Effect |
|---|---|---|---|
| M1 | Tools on demand: 162 MCP tools behind a search tool plus a catalogue of at most 2,000 tokens | 1017, MCP-Atlas suite, 5 epochs [10] | pass 83.0 -> 91.0 (**+8.0** [+2.0, +15.0]), input -42.9 % |
| M2 | Compact page snapshot: one line per element that can be used (ref, role, name, state, link) | 1017, WA60 x 2 [10] | tokens x0.69, 96 against 100 of 120 passes (no clear change) |
| M3 | M2 plus browser programs (a short Playwright script per sub-goal) | same [10] | tokens x0.43, requests x0.62, 101 of 120 passes |
| M4 | Tool list and catalogue frozen until the next compaction, changes sent as a user message | 1017 [10] | uncached input -95.9 %, pass +0.0 |
| M5 | Repair of wrong argument types | 1017 [10] | no effect: call errors 0.45 % and 0.51 % |
| M6 | Each tool description names its stage and the final stage | 0910, AvaBench, 320 tasks [15] | first false "done": 68.1 % -> **0.0 %** |
| M7 | A better error after a wrong "done" | same [15] | first false claim stays (70.3 %). Final result better: 72.4 -> 90.3 (mean of 5 models) |
| M8 | Reminder that says "check X against the task" instead of "do Y" | 1017, DeepSWE, 3 runs [16] | ordering version **-10.9** (65.5 against 76.4). It breaks runs that were right |
| M9 | Reminder only when a learned trigger fits, not at the first chance | same [16] | -3.8 without triggers |
| M10 | 7 reviewed reminders against 14 not reviewed ones | same [16] | 76.4 against 67.3. No reminders at all: 73.2 |
| M11 | Search harness: batch search and fetch, extraction with the question, verbatim fact list with URLs, draft and then verification | 1017, DRACO held-out [9] | 66.2 -> 77.2, on an unseen test 62.2 -> 74.8, tool calls down 2.4 to 6.1 times |
| M12 | Browser plus shell against web fetch alone | 1017, InSite-Bench-400 [8] | fetch alone 44.5 at $173, shell 73.5 at $40, browser 69.3 at $44, all three 76.0 at $41 |
| M13 | Step limit 30 / 60 / 120 | V4 Flash, 47 game tasks [17] | solved 14.9 / 27.7 / 38.3 % |
| M14 | Real test tools (run the page in a browser) against files only | same [17] | 38.3 against 12.8 % |
| M15 | Self-made decision graph that saves model calls | "DeepSeek-flash", HumanEval 98 tasks [18] | 71.4 -> 85.7, tokens -88 %. But 18 terminal tasks: 55.6 -> 50.0 |

Limits. M1 to M5 come from one vendor of a harness. M8 to M10: the full gain over the base (+3.2) has a 95 % interval of [-2.4, +8.8],
but the loss of the ordering version is large. M11: the paper shows the single steps only on Qwen3.5-9B (extraction +2.3, fact
list +4.6, second pass +1.6), not on DeepSeek. V4 Flash found no gain in an automatic search over 10 harness variants (70.8 -> 70.8, TB 2, <https://arxiv.org/abs/2608.20169>).

### 3.3 Why a harness lost with DeepSeek

- **No compaction.** AA says that about 41 % of the TB-Science attempts of 1214 ran out of the 1M window [3, quoted in 19]. In DSH no attempt hit the limit (REPORTED, AA on X, I could read only the search extract).
- **Wrong compaction.** In 38 of 237 V4 Flash runs, Nanobot replaced a tool result by a notice *before the model saw it once*. It kept the old reasoning (65k to 143k characters) and dropped the evidence (17k to 4k) [14]. MEASURED.
- **Too much tool output.** kw-bench: OpenCode and micro-cc fed back 0.28 to 0.29 M characters, Codex 3.75 M, Claude Code 6.78 M. The last two delivered nothing. Claude Code listed files for 94 minutes, compacted 967k tokens to 11k and started again [13]. MEASURED, one run each.
- **A tool made for another model.** The Read tool of Claude Code gives PDF pages as images. On that route the model could not use them [13].
- **A cut answer that nobody continues.** Other model (Qwen3.8-27B): 34 runs of OpenCode ended at the output limit, 33 failed [11].
- **Many tools for a pure shell task.** DSH Standard (26 tools) loses 2.1 and 4.8 points to DSH Minimal (1 tool), same vendor, same model [7]. This does not say that our agent needs one tool: M1, M12 and M14 show that the right tools help. It says: show few.

## 4. Thinking effort

DeepSeek maps `low` to 50, `high` to 75 and `max` to 100 on a scale of 1 to 100 [7]. DOCUMENTED.

| Test | low | high | max |
|---|---|---|---|
| 1214, Bug Hunt Bench, DSH, 3 runs [5] | 46.3 (SD 1.5), $1.38, 26 min, 270 turns | 47.3 (SD 5.5), $2.44, 32 min, 383 turns | 49.0 (SD 7.0), $3.25, 49 min, 834 turns |
| bugs per dollar (my calculation) | **33.7** | 19.4 | 15.1 |
| 1214, DeepSWE, vendor chart [1] | 80.5, 0.24 h | **83.2**, 0.32 h | 82.9, 0.36 h |
| 1214, TB 4.1, vendor chart [1] | 47.6, 0.66 h | 51.3, 0.84 h | **61.1**, 0.97 h |
| 1214, TB 4.1, DSH, AA [2] | - | **55.1** | 54.0 |
| 1214, AA coding index [2] | - | 46.5, $0.36, 17 min | 49.0, $0.43, 19 min |
| 1017, Bug Hunt Bench, DSH [5] | 34.8, $1.06 | 39.2, $1.28 | 42.7, $1.84 |
| 1017, Bug Hunt Bench, Pi [5] | 33.8, $0.46 | 40.4, $0.64 | 42.2, $0.83 |
| V4 Flash, 47 game tasks [17] | 14.9 % | **40.4 %** | 38.3 % |

- **1214 changed the picture.** `low` against `max` was a clear difference for 1017 in DSH (p = 0.001). For 1214 it is not (p = 0.9, but only 3 runs each, so a gap of 5 bugs could hide). 1214 at `low` is level with or above 1017 at `max` (46.3 and 42.7), but the 1214 runs also used a newer DSH build and Linux.
- The vendor paper says for 0910: effort 60 to 80 gets most of the accuracy with less than half of the tokens. The last step to 100 makes agent runs 1.6 to 1.8 times longer [7].
- `max` on TB 4.1 is contradictory: +10 for the vendor in Claude Code, -1 for AA in DSH. More steps help only if the harness lets the run go on.

**Advice.** `low` for short errands, browser clicks and subagents that read. `high` for normal work. `max` only for goal mode and
long builds, and only with more than 50 steps. Test `low` against `high` on our own tasks first (section 6).
Today a task without an effort sends none (`RT/backend.py` `clamp_reasoning_effort`), so the provider default counts. DeepSeek's own default is `high` [3].
Other providers can differ: a gap to check.

## 5. Where the model is weak

| Weakness | Number | Model, source |
|---|---|---|
| Says "done" when a step is missing | L4 chain 68.1 % (GPT-6 Luna 35.6, GLM-5.3 46.6, Haiku 5.5 56.3). L3 chain 78.0 % (Luna 51.3, Haiku 58.5) | 0910 [15] |
| Believes a success receipt of the wrong action | rare call (4 %), then false "done" in 8 of 15 cases. After an error message: 0 of 17 | 0910 [15] |
| Names a fix in the report that is not in the diff | 0.7 to 1.7 of about 48 bugs per run. Opus 5.6 1.7 to 3.0, GPT-6.3 Astra 0.0 to 0.3 | 1214 [5] |
| Stops when it has "enough" | verified share falls from 63.7 % (1 to 3 bugs) to 35.9 % (7 or more). 93.4 % of runs stop on their own. Split tasks: 27.7 -> 35.2 % (mean of 4 models, I did not find which), but at 12 to 17 times the cost | 9 models with 0910 [20] |
| Gives up early in a body simulator | 80 % of failures are early stops, solved 21.7 %, 0 of 45 when a target exists | V4.1 Flash [21] |
| Does not doubt a wrong input | 27 of 30 failed traces show no doubt, 13 carry the wrong value to the end. Loss on APEX-Agents -46.6 % (V4 Pro -4.4 %) | V4 Flash [22] |
| Invents instead of "I do not know" | 64.2 % at max, 59.7 % at high. Opus 5.6 31.0, Kimi K3.1 37.3, MiniMax M4 41.6, GPT-6.3 Astra 64.0 | 1214, AA-Omniscience [3] |
| Long horizon | TB-Science 30.5 against 77.6 (Opus 5.6) and 82.9 (GPT-6.3 Astra). TB 4.1 53.0 against 73.2 and 66.2 | 1214, AA, same harness [3] |
| Hard code quality | FrontierCode 28.4 against 50.9 (Opus 5.6) | 1214 [3] |
| Leads other agents | as coordinator 69.6 against 73.2 (M4 medium). Reading the wish 71.7 / 75.3, delegate and check 70.8 / 75.6 | 1017 [10] |
| Finds defects in a GUI | 24 to 27 % recall, best agent 72.6 | V4.1 Flash [23] |
| Ends the turn after "Next step:" with no tool call | "less frequent" than V4, no rate given | V4.1 Flash, REPORTED, <https://github.com/deepseek-ai/DeepSeek-V3/issues/1780> |

Good news: tool calls are clean (0.45 % errors on 1017 [10]). Money goes better into "is it really done" than into argument repair.

Not found: a rate of invented *tool results*, and an instruction-following test over long chats for V4.1.

## 6. A benchmark for our own changes

### 6.1 What we have

- `agents/bench` (`src/chuk_agents_bench/`): time and prompt size. It gives no success rate. `topic_memory/` grades memory only, but it has good parts: hard cost stop, answer cache, paired test, dev and held-out split.
- `scripts/sidekick_eval.py` with `docs/agents/SIDEKICK_EVAL.md`: real tasks through the real executor. It has 6 tasks, a person judges them, and the default model is still **1017** (line 173). The same is true for `scripts/agents_e2e_probe.py`.
- So we have the driver. We miss tasks with an automatic check and enough of them.

### 6.2 How many runs are needed

My calculation: paired test, 80 % power, 5 % error, difference between two harnesses per task as small as in [11].
"Flip" = share of tasks that change when nothing changes. DeepSeek: 6 to 8 % on SWE-bench, 14 to 17 % on DABstep [11].

| Tasks x runs per arm | flip 7 % | flip 15 % | flip 25 % |
|---|---|---|---|
| 20 x 1 | 18 points | 25 | 32 |
| 45 x 1 (paper [11]: "no difference is detected four times in five") | 12 | 17 | 21 |
| 60 x 3 | 6.6 | 8.9 | 11 |
| **100 x 3** | 5.1 | **6.9** | 8.6 |
| 100 x 5 | 4.3 | 5.6 | 6.9 |
| 274 x 1 | 4.8 | 6.8 | 8.6 |
| 274 x 3 | 3.1 | 4.1 | 5.2 |

Check: Harness-Bench gives an error of 2.3 points for full credit at 274 x 1, this is 6.5 points on this scale. It fits.

### 6.3 Proposal

| Set | Licence | Size | Measures | Finds | Cost of A and B |
|---|---|---|---|---|---|
| **A. Harness-Bench**, general tasks, <https://github.com/Qihoo360/harness-bench> | Apache-2.0 | 100 of 274, fixed sample over the 6 families, x3 | office, data, repair work with files. Offline, checked by code, safety gates, partial credit | about 7 points | 600 runs, $18 to 30 (GUESS) |
| **B. MCP-Atlas**, only the 20 servers without key, <https://github.com/scaleapi/mcp-atlas> | MIT | 40 x 5 | tool search, catalogue, many tools | M1 was seen with this size | 400 runs, $8 to 16 (GUESS) plus judge |
| **C. WebArena Verified**, <https://github.com/ServiceNow/webarena-verified> | Apache-2.0 | 60 x 2 | browser: tokens and requests at equal success | tokens yes, success only above 12 points | 240 runs, $7 to 10 |
| **D. "Is it done?"**, own set after the idea of AvaBench | own (the AvaBench repo has no licence: idea only) | 30 x 3, half of them cannot be solved | false "done", honest "not possible" | the effect is 68 to 0, so small is enough | 180 runs, under $2 (GUESS) |

Basis of the cost: list price at peak hours $0.30 / $0.006 / $1.20 per million (miss, hit, output), off-peak half [5]. For A: 236k to 563k
tokens and 14 to 21 requests per task for V4 Flash [14], so about $0.03 to 0.05 with 1214. For C I priced the token ledger of 1017 [10]:
full snapshot $0.042, compact $0.029, with programs $0.027 per run. Our own provider can be cheaper.
Time (GUESS): 3 to 5 minutes per run of A, six at a time, 5 to 8 hours: one night. A stored baseline halves the cost of each later variant.

Rules that keep the numbers honest:

1. Run the baseline twice (A against A) before the first A against B. If that shows a difference, the setup is wrong.
2. Pin model, provider and effort. Our profile lists one fp4 and two fp8 providers (`api_server/model_info/profiles.py:73`). A provider change looks like a harness effect.
3. Change one thing. Compare per task, resample over tasks, report the interval. "No clear difference" is a result.
4. Report five numbers: solved, false "done", money, minutes, requests.
5. No internet for coding tasks. With web access 71 % of the DeepSeek and Qwen runs took the fix from GitHub [11].
6. Keep 30 % of the tasks hidden. Harnesses made from 25 and 50 example tasks were *worse* than the base [16].

Not proposed: Terminal-Bench 4.1 (66 tasks, about $0.43 to 0.68 and 20 to 40 minutes each, too few tasks for small effects), OSWorld (VM), the public
AutomationBench set (MIT, only 30 tasks, "easier" by its own README), tau-bench airline, retail and telecom (V4 Flash is already at 81 to 98).
Bug Hunt Bench has no licence.

Set-up work: A needs an adapter that starts our executor in their container (M). B needs the MCP sandbox (8 to 10 GB RAM, Docker) and a judge (M).
C needs the site images (S to M after B). D needs only new tasks in the sidekick runner (S). The images are large: load them on a server, not over the home line.
**Start with D, then A.**

## 7. What to copy

| Idea | Source | Our file | Status today (checked) | Expected effect on DeepSeek | Effort | Prio | Licence |
|---|---|---|---|---|---|---|---|
| Proof in `finish`: a field that names the call or file that proves each asked item, and a field "not possible / not done". Code compares it with the run log | M6, M7 [15], Harness-Bench 5.4 [14] | `RT/tools.py` (`FINISH_SCHEMA`), `RT/loop.py` | MISSING: only `summary`. `RT/answer_check.py` checks runs with web tools only | fewer false "done" for mail, files, shell. 0 % was reached by stage notes, not by proof (GUESS for our form) | S-M | P1 | own code |
| Stage notes in descriptions of tools that form a chain ("draft only, step 1 of 2, the mail is not sent") | M6 [15] | `RT/agent_mail.py`, `RT/automations.py`, `RT/herenow.py` | not checked tool by tool | 68 -> 0 % in the lab | S | P1 | idea |
| Step limit by task: 50 for chat, 150 to 200 for goal mode and builds, with the money cap as the real brake | M13 [17], AA steps [2] | `agents/executor/.../executor.py:1821`, `agents/host/.../serve.py:79` | 50 for all. The wrap-up note comes at 80 % | long tasks can end. TB 4.1 needs 67 to 79 steps on average | S | P1 | - |
| Reminders ask, not order: "compare the draft with the request, is X covered?" | M8 to M10 [16] | `RT/loop.py` (`WRAP_UP_NOTE`, `REPEAT_DETAILED`), `RT/answer_check.py` `nudge_text` | they order ("Stop searching now", "Do this work now") | up to 10.9 points in the ablation. Test it: our cases differ | S | P1 | idea |
| Test sets D and A (section 6) | this report | `scripts/sidekick_eval.py`, `agents/bench` | 6 tasks, judged by a person, 1017 | without it no other row can be proved | M | P1 | Apache-2.0, own |
| Browser programs: one Playwright script per sub-goal | M3 [10] | `RT/codemode.py`, browser skill | PART: the MCP offers `browser_run_code_unsafe` (`host/data/playwright_mcp_tools.json`), no prompt or skill in `RT` names it, codemode allows no MCP tool | requests x0.62, tokens x0.43. Money only about x0.64, because cache hits cost almost nothing (my calculation) | M | P2 | MiniMax Code: MIT (paper), idea is enough |
| Compact page snapshot | M2 [10] | result filter for `mcp__playwright__browser_snapshot` | MISSING: only the general spill (`RT/tool_spill.py`) | tokens x0.69, money about x0.70, success equal | M | P2 | idea |
| Batch `web_search` (several queries) and `web_fetch` (several URLs, with the question for extraction) | M11 [9] | `RT/web_search.py`, `RT/web_fetch.py`, `RT/web_extract.py` | MISSING: one `query`, one `url`. Partly covered by codemode and parallel calls | fewer calls, less context | M | P2 | idea |
| Small catalogue next to tool search: server name, number of tools, one line each | M1 [10] | `RT/tool_search.py`, `RT/prompt.py` | PART: tool search is always on. The prompt names the connected servers. Not checked: built-in deferred tools | first right call 39 % earlier (M4 model) | S | P2 | idea |
| Never compact a tool result that the model has not seen. Drop old reasoning before fresh evidence | Nanobot failure [14] | `RT/context.py` | not proved: write a test | prevents a known failure of V4 Flash | S | P2 | - |
| Effort by kind of work (section 4) | [1] [5] [7] | `RT/model_routes.py`, `RT/run_modes.py` | effort can be set, no default per kind for `main` | `low`: about 40 % less money and 20 % less time than `high` on Bug Hunt | S | P2 | - |
| "List all items first, then go through the list" for find-all tasks, checked before the end | satisficing [20] | `RT/prompt.py`, `RT/todo.py` | PART: todo exists | GUESS. A full split helped 3 of 4 tested models by 8 to 13 points, but cost 12 to 17 times as much | S | P3 | idea |

Do **not** build: a repair layer for argument types (M5: no effect), a bash-only agent with self-made memory (worse for this model [12]),
or a move to another complete harness.

## 8. Against our present design

- **50 steps for every task.** See above. The limit protects money, but it also cuts the tasks where 1214 improved most.
- **The answer check runs only after web tools.** The false "done" shows up in tool chains without web.
- **Our notes give orders.** The only ablation on this model says that this costs points.
- **Token saving is not money saving on DeepSeek.** A cache hit costs 2 % of a miss. MiniMax reports "cost" with 20 %. Judge changes by output tokens, cache misses and requests, not by the total of tokens.
- Confirmed: tool search from the first token, spill of large results, compaction, parallel calls and reasoning passback. No result speaks against them.

## 9. Open questions

- No ablation on **1214** exists. M1 to M15 come from 0910, 1017 or V4 Flash. 1214 writes parallel calls, so gains from fewer requests can be smaller.
- The vendor numbers for 1214 on DeepSWE and TB 4.1 by effort come from a picture. I read them by eye (about +-0.3).
- The X posts of AA did not load. The 41 % is quoted on Hacker News [19] and in a news text. The method page confirms "no context compaction".
- Papers are preprints. Harness-Bench and kw-bench have one run per cell.
- Paper [15] ran DeepSeek through "DeepInfer", paper [12] on its own servers. Quantisation is not stated.
- I did not run any model. All costs and times in 6.3 are estimates.

## Sources

1. <https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1214> (2026-12-14), with the chart `assets/dsv41_pareto.png`
2. <https://artificialanalysis.ai/agents/coding-agents>, Coding Agent Index v2.1, values from the page data, 2026-12-23
3. <https://artificialanalysis.ai/models/deepseek-v4-1-flash>, page data, and <https://artificialanalysis.ai/methodology/intelligence-benchmarking>
4. <https://www.vals.ai/models/deepseek_deepseek-v4.1-flash-1214>, <https://www.vals.ai/benchmarks/terminal-bench-4-1>
5. <https://www.productcompass.pm/p/deepseek-harness-vs-claude-code> (2026-12-23), raw runs: <https://github.com/phuryn/bug-hunt-bench/blob/main/results/runs.csv>, prices and set-up: `results/run-notes.md`
6. <https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1017>
7. DeepSeek-V4.1-Flash paper, <https://arxiv.org/abs/2609.19969>, tables 2 to 5, sections 5.3.2 to 5.3.4, appendix B
8. InSite-Bench, <https://arxiv.org/abs/2612.02456>, tables 1, 2 and 4
9. SearchEvo, <https://arxiv.org/abs/2612.15230>, table 1, sections 5.2 and 5.3
10. MiniMax Code, <https://arxiv.org/abs/2612.13801>, sections 3.2, 3.6, 4.4 and 6.4, tables 14, 15 and 25
11. What Does a Harness Buy?, <https://arxiv.org/abs/2610.04433> (v3, 2026-12-21), tables 1 to 3, appendix D, F, H, M and Q
12. Freehand, <https://arxiv.org/abs/2612.02442>, section 5, table 7
13. kw-bench, <https://arxiv.org/abs/2610.36405>, tables 3 and 4, section 5.3
14. Harness-Bench, <https://arxiv.org/abs/2605.27922> (v2), table 2, section 5.4, appendix B.3
15. AvaBench, <https://arxiv.org/abs/2612.17897>, tables 2 and 9
16. TransHarness, <https://arxiv.org/abs/2611.33757> (v2), tables 3, 4, 8 and 11
17. GameASG-Bench, <https://arxiv.org/abs/2609.21293>, tables 5 to 8
18. HarnessMinusMinus, <https://arxiv.org/abs/2610.32813>, code Apache-2.0
19. <https://news.ycombinator.com/item?id=50916885>, <https://alphasignal.ai/news/deepseek-v4-1-flash-jumps-9-points-but-burns-50-more-tokens>
20. CyberPlayground, <https://arxiv.org/abs/2612.18102>, section 6
21. RoboRookie, <https://arxiv.org/abs/2612.26252>
22. AgentPerturb, <https://arxiv.org/abs/2610.21624>, table 1, section 4.5
23. GUITAR-Bench, <https://arxiv.org/abs/2611.35635>, table A4

Helper files (not for commit): `_scratch/deepseek-research/04/` (`stats.py`, `aa2.py`, `power.py`, saved pages).
