# 11: OpenHands, SWE-agent, mini-swe-agent, goose, Letta Code (CHAT-424)

Read on 2026-12-23. This file adds to `docs/research/HERMES_AND_OTHER_AGENTS.md` sections 4 to 6 (2026-11-04).

| Clone | Commit, date | Licence |
|---|---|---|
| openhands-sdk | `99d65a6`, 2026-12-23 (before: `a6af570`, 11-04) | MIT |
| OpenHands (frontend) | `a8218f2`, 2026-12-23 | MIT |
| goose | `2c15ebd`, 2026-12-22 (before: `71dd9a9`) | Apache-2.0 |
| letta-code | `8ff5ec2`, 2026-12-23 (before: `8762b9b`) | Apache-2.0 |
| mini-swe-agent | `eea7bc9`, 2026-12-18 | MIT |
| SWE-agent | `3ea751c`, 2026-07-16 | MIT |

`RT` = `agents/runtime/src/chuk_agents_runtime`. Our code: `fef7a74a8` plus the working tree.
Model names: **0910** = V4.1 Flash, first release. **1017** and **1214** = the later V4.1 Flash versions.
"Report NN" = the other files in this directory. No code from a clone was run.

## 1. Result

1. **One bash tool is as good as a big harness for shell and code work.** On 0910, DeepSeek measured 1 tool against
   26 tools in its own harness: 72.6 against 70.5 (DeepSWE) and 90.6 against 85.8 (Terminal-Bench 2.1).
2. This does not mean that Agents needs one tool. The tests have no web, mail or browser. We declare 16 tools
   (2,721 tokens). Test a smaller set for shell tasks. Do not cut on belief.
3. **With the same model, harnesses differ more in cost than in score.** goose: 5 harnesses, no significant difference in
   pass rate, but $0.67 to $1.14 per trial.
4. The harnesses that start many subagents cost 2 to 6 times more on the same model and do not score higher.
5. **OpenHands stops a run after 4 identical failed calls. We only write notes.** Our logs hold a chain of 17 (report 17).
6. **Hand-written skills give DeepSeek a lot:** V4 Flash 27.5 to 44.7 %. Skills that the model writes before the task
   make other models worse (-8 to -12 points). Our background review writes skills when a run ended normally. It does not
   check that the result was right.
7. Code mode is not proven for coding: -2.9 points and 0 on 0910. goose has +6.7 on Sonnet 4.6, from one trial per task.
8. OpenHands has no DeepSeek prompt. Its DeepSeek work is a feature table, and that table misses the dated name 1214.
9. I found no measured effect for Letta's memory blocks or for its reflection.

## 2. Findings: how many tools?

### 2.1 DeepSeek's own table (0910, not 1214) - MEASURED by the vendor

Source: model card <https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash> and arXiv 2609.19969, section 5.3.4 and
appendix B.1. Same checkpoint, effort max, 1M context, 500 steps at most. 8 runs per task (DeepSWE v1.1, 113 tasks)
and 3 runs (Terminal-Bench 2.1).

| Scaffold | Tools | DeepSWE v1.1 | Terminal-Bench 2.1 |
|---|---|---|---|
| mini-SWE (v2) | 1 (`bash`) | **74.2** | 90.3 |
| DSH Minimal | 1 (`bash`) | 72.6 | **90.6** |
| DSH Standard | 26 | 70.5 | 85.8 |
| Claude Code 2.1.251 | native set | 69.8 | 88.0 |
| DSH PTC (code mode) | `run_code` over 24 | 67.6 | 85.8 |
| Pi | file, shell, search | 66.2 | 86.1 |
| Codex | adapted set | 65.6 | 84.1 |
| OpenCode | file, shell, task | 65.5 | 85.0 |

How sure is this? I calculated simple binomial errors. They ignore that the same tasks repeat, so real errors are larger.

- 1 tool against 26 tools in DSH: 1.0 standard errors on DeepSWE, 1.7 on Terminal-Bench. This is a direction, not a proof.
- mini-SWE against code mode on DeepSWE: 3.1 standard errors. This one is solid.
- DeepSeek trained the model for many steps in DSH Minimal (same paper, figure 7). So a part of the lead can be training.
- The paper also trained on Claude Code, OpenCode, Pi, DSH Standard and PTC (figure 8).

For 1214 there is no such table. Its card says that the coding scores come from the Claude Code harness
(<https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1214>, DOCUMENTED). Report 04 lists 1214 on Terminal-Bench 4.1
with mini-swe-agent (53.0) and DSH (54.0), both from Artificial Analysis. That is equal. I did not check the 53.0 again.

### 2.2 Same model in 15 harnesses - MEASURED by Artificial Analysis

Source: <https://artificialanalysis.ai/agents/coding-agents>, "Harness Comparisons", index v2.1. I read the numbers from the
page data (`_scratch/deepseek-research/11/aa_rows.json`). Default settings, effort max, 3 attempts per task.
No DeepSeek model is in this comparison. DeepSeek runs there only in DSH. The table shows 9 of the 15 harnesses.

| Harness | GPT-6 Luna: index | cost | calls (from subagents) | GLM-5.3-Flash: index |
|---|---|---|---|---|
| Codex | 25.9 | $0.19 | 88 (0) | 27.8 (15th) |
| **mini-swe-agent** | **25.1 (2nd)** | $0.16 | 89 (0) | **37.9 (3rd)** |
| Muse Code | 23.2 | $0.61 | 296 (118) | 32.4 |
| OpenCode | 22.9 | $0.16 | 125 (0) | 38.5 |
| Claude Code | 22.2 | $0.18 | 143 (1) | 38.9 (1st) |
| DSH | 21.9 | $0.35 | 224 (91) | 37.4 |
| Pi | 21.2 | $0.11 | 91 (0) | 29.8 |
| ZCode | 21.1 | $0.97 | 529 (285) | 36.8 |
| Kimi Code CLI | 20.4 | $0.34 | 262 (156) | 37.5 |

- A harness that is best for one model can be last for another (Codex: 1st and 15th). So a rank is not portable.
- GLM uses the shell for most calls in every harness (139 of 182 calls in Claude Code). Extra tools stay mostly unused.
- The harnesses with 90 or more subagent calls on Luna cost $0.34 to $0.97. The best two use no subagent. This is a
  correlation. The page does not test subagents alone.
- 1214 in DSH: max 49.0 ($0.43, 1,163 s), high 46.5 ($0.36, 1,007 s). On Terminal-Bench 4.1 high is not worse (55.1 against
  54.0). On FrontierCode max is better (29.5 against 25.1).

### 2.3 Same model in 5 harnesses - MEASURED by goose

Source: goose blog 2026-10-28, `documentation/blog/2026-10-28-same-brain-different-bill/index.md`. Model gpt-6.1-sol, effort high,
Terminal-Bench 4.0, 62 tasks x 5. A proxy counted all tokens.

| | goose | Pi | OpenCode | Codex | Hermes |
|---|---|---|---|---|---|
| Pass rate % | 51.9 | 48.7 | 53.9 | 54.8 | 52.3 |
| Cost per trial | $0.67 | $0.67 | $0.83 | $0.88 | $1.14 |

No pass rate differs from goose at 95 %. The author sells goose, but the method is open.

### 2.4 What mini-swe-agent does

Paths in `src/minisweagent/`. DOCUMENTED.

- One tool: `bash {command}` (`models/utils/actions_toolcall.py`). Each command runs in a new subshell. No shell state.
- Several calls in one turn are allowed. They run one after the other (`agents/default.py`, `execute_actions`).
- Output over 10,000 characters: first 5,000, last 5,000, the number of cut characters, and a tip to use a narrower command.
- A reply without a tool call is an error. The model gets a template with the right form. After 3 such errors in a row the run ends.
- If the output limit cut the reply, the template says: be more concise, think briefly, make one call (`config/benchmarks/swebench.yaml`).
- Context compaction is on by default in the current version, 3.1.0 (`context/compact.py`). At 90 % of the window it appends the summary request
  to the same conversation with the tools still declared and `tool_choice: none`. The prefix cache stays valid.
- Task advice in the prompt: read, reproduce with a script, fix, run the script again, test edge cases.
- It has no DeepSeek code. The `reasoning_content` goes back because the full message is stored and sent again.

Older scores on SWE-bench Verified, bash only (<https://www.swebench.com>, MEASURED): V3.2 Reasoner 60.0 (v1.17, text format),
V3.2 high 70.0 (v2.0.0, native tool calls), Claude 4.5 Opus 76.8. OpenHands has 71.6 for V3.2 Reasoner in its index.
Vals (archived page, MEASURED): V4 Pro 0813 96.4, V4 Flash 0731 88.8 at $0.01 per task, all with mini-swe-agent.

### 2.5 What this says about our tool count

MEASURED here: I built the default agent with the fixture of `agents/runtime/tests/test_prompt_budget.py`. It declares 16 tools
with 2,721 tokens. 32 built-in tools and 24 test MCP tools are hidden behind `search_tools`. The system prompt has 4,509 tokens.

- We are between "1 tool" and "26 tools". The big saving (64 to 16 tools) is already done.
- Report 18 tested 1214 with 5, 20 and 60 tools: no wrong pick in 45. So wrong picks are not the reason for the DSH gap.
  GUESS: the reason is the longer prompt, more habits to choose from, or the training in Minimal mode.
- `edit_file` and `apply_patch` are hidden (`RT/tools.py:641-644`). A code task pays one search round and a changed tool list.
  The model can also edit with the shell. Nobody measured which way is better for 1214.
- Use mini-swe-agent as the control in our own test. If we do not beat one bash tool on shell tasks, our extra layers cost money for nothing.

## 3. Findings: OpenHands SDK

### 3.1 DeepSeek code - DOCUMENTED

- Feature table: `llm/utils/model_features.py:253-285`. For V4 Pro, V4 Flash and V4.1 Flash it sends `reasoning_content` back.
  For V4.1 Flash it also turns on images. Only V3.2 still gets plain string content.
- **Bug for our model:** the entry is `deepseek-v4.1-flash` without a star (line 279). The match is `fnmatchcase`. So
  `deepseek-v4.1-flash-1214` does not match, and its reasoning is not sent back. Our check is a substring and does not have this
  fault (`RT/pai/model.py:166`). But report 16 found that `api_server` drops the field later. Fix that first.
- No DeepSeek prompt text exists. `context/prompts/sections/static.py:464` has text for Claude, Gemini and GPT-5 only.
- `llm/utils/image_delivery.py` counts the images in the final HTTP body. It stops the request when the adapter lost one.
  Reason: LiteLLM removed images for DeepSeek without an error. A test of this kind is useful for our proxy.
- Since v1.73.1 the reasoning goes back only on the same route (model, provider, endpoint), PR 7310. We have the same rule in the
  chat API (#96), not checked for Agents.

### 3.2 Function calls as text, and repair

- `llm/mixins/fn_call_converter.py`: for models without native tool calls. It writes the tools into the system prompt as
  `<function=name><parameter=x>`, adds one worked example, uses a stop word, and allows one call per turn. DeepSeek V4 and V4.1
  do not use it. **Do not copy it.** 1214 has native calls, and one call per turn would remove its parallel calls.
- `agent/utils.py`, native calls. Repairs: raw control characters, lists or objects sent as a JSON string, a string sent as a list of
  parts, garbage after valid JSON, XML pieces in a tool name, tool aliases (`bash` to `terminal`).
- goose has the same idea (`crates/oi-kit-provider-types/src/json.rs`). It has one good rule: do not repair arguments that look cut
  off. Report an error, so that a half command never runs.

How often is this needed? MEASURED by an OpenHands user (issue 5610, 2026-10-08): 538 validation errors in 18,401 calls (2.9 %) in
87 chats. 7 of the chats used V4 Flash, most used GLM 5.3 Flash. The largest group is an invented `description` field (120).
Issue 5608 shows that V4 Flash can mix the fields of the next call into the current one. PR 5488 (open) wants to drop unknown fields and
names an `index` field from DeepSeek. PR 4845 (open) parses DSML that leaks into the text.

Our side. MEASURED offline with the real `ToolRegistry`:

| Bad call | Result today |
|---|---|
| unknown field `index` | `TypeError: cmd() got an unexpected keyword argument 'index'`, the call is lost |
| array sent as `"[\"a\"]"` | the tool gets a string |
| `"3"` for type `["integer","null"]` | the tool gets a string |
| tool name `bash` | `unknown tool: bash`, without a hint |
| raw newline inside a JSON string | rejected (`ANY_ARGS.validate_json`), one round lost |

Report 17 saw no broken JSON and no DSML leak in 1,859 calls of 1017. Report 18 saw 75 of 75 valid calls on 1214. So repair is cheap
insurance. It is not a big gain.

### 3.3 One tool with many commands, or flat tools

PR 7373 (open, December 2026), MEASURED on Ripple-65B, not DeepSeek: `file_editor` with a `command` field gives 4.56 times more parser
rejections per call than flat `read`, `edit`, `write` (0.389 % against 0.085 %, p = 0.0085). OpenHands also lost 53.8 % of the runs to
empty patches, OpenCode 3.3 %. PR 7409 lets the user turn off the extra `security_risk` and `summary` fields for the same reason.

Our core tools are flat. `memory`, `skill_manage`, `dashboard`, `preview_tab` have an `action` field. On 1214 the shape made no
difference (report 18). So do not rebuild them. Fix the one real fault: `dashboard` declares an object without properties (report 17).

### 3.4 Stuck detector

`conversation/stuck_detector.py`, window of the last 20 events, reset by a user message. New since November: parallel calls count as
one attempt, the user can continue a stuck run, and invalid calls are compared by their failing fields.

| Rule | OpenHands | Ours (`RT/loop.py:524`, `_track_call`) |
|---|---|---|
| same call, same result | 4 times: stop | note at 3, 5 and 8. The result is not compared. Never stops |
| same call, error | 3 times: a note with the error text. 4 times: stop | same notes, without the error text. Never stops |
| A, B, A, B, A, B | 6 events: stop | not found |
| agent text without action | 3 messages: stop | does not apply, text ends our run |

One weakness: for valid calls OpenHands also compares the visible text next to the call (`event1.thought`, line 517). A model that
writes new text each time is never found. Compare only the tool, the arguments and the result.
Our logs: 44 of 45 `dashboard` calls failed, the longest chain of identical calls was 17, and the notes did not stop it (report 17).
I found no published number for the effect of the detector.

### 3.5 Condenser

- `context/condenser/llm_summarizing_condenser.py`: starts at 240 events (it was 80 until 2026-12-18, PR 7408, "too early for
  models with a large window") or at the token limit. It cuts to half and keeps the first 4 events.
- It refuses to condense when it would remove less than 10 % of the events, or when the range holds only old summaries (PR 7376).
- If the summary fails, it cuts each event text by 20 % more and tries again, up to 5 times.
- Effect, MEASURED by OpenHands in April 2025, model not named in the text, a part of SWE-bench Verified: cost per turn below half, solved
  54 % against 53 %. This is old. The cost result does not carry over to DeepSeek, where a cached token costs about 1/50
  (`docs/agents/COMPETITOR_IDEAS_2026-11-24.md`, section 6).
- Better number for our model: Terminal-Bench Science, 1214, 30.5 without and 46.5 with compaction, but in two harnesses (report 04).

### 3.6 Critic and verification

- Two parts. `AgentFinishedCritic`: the run must end with `finish` and a non-empty patch. `APIBasedCritic`: a small trained
  model scores the whole run and gives labels. Below 0.6 the agent gets "review what you've done", 3 times at most.
- Effect, MEASURED (blog 2026-03-05, arXiv 2603.03800): choosing the best of 8 runs gives 73.8 % against 57.9 % for a random one,
  on the tasks where runs disagree. A critic trained only on benchmark data has an AUC of 0.45 to 0.48 on real work. The best one has 0.69.
- **No number exists for "send the agent back to improve".** That is the mode that we use.
- For us: 0.69 is weak. Do not add a trained critic. `RT/answer_check.py` checks concrete conditions of the request, which is a
  better question than "how likely is success". Take the 24 labels (`critic/impl/api/taxonomy.py`) for our own error statistics.

### 3.7 Security

- `security/defense_in_depth/`: parses the shell with tree-sitter. Three fixed rules: download then run, raw disk write, recursive
  delete. What it cannot resolve is UNKNOWN, not LOW. Our `RT/safety_floor.py` has the same rules and also fails closed.
- `security/toolshield_llm_analyzer.py`: a separate model judges the action together with the recent actions, because an attack can be
  spread over harmless steps. Our `RT/auto_review.py` gives the reviewer the user's messages, the attachments and the one call. It does not
  give the earlier actions. A list of the last 10 tool names and targets (no results) would close this gap. S, P3.
- The self-rated `security_risk` field (old idea OH2) lost value: OpenHands now lets users turn it off. Drop OH2.

### 3.8 Browser

14 flat tools in `openhands-tools/openhands/tools/browser_use/definition.py`: open, click, type by element number, state, content as Markdown
with a start position, scroll, tabs, storage, recording. A screenshot comes only on request. After 3 timeouts in a row it restarts the browser,
and the last try has a shorter limit. No browser benchmark is published for it. Reports 14 and 15 go deeper.

### 3.9 OpenHands Index - MEASURED by OpenHands

Source: <https://github.com/OpenHands/openhands-index-results>, `results/<model>/scores.json`. Score in %, cost per task.
**V4.1 Flash is not in the index.** The newest DeepSeek entry is V4 Pro of 2026-05-16.

| Model | SWE-bench | commit0 | SWT-bench | GAIA | Multimodal |
|---|---|---|---|---|---|
| DeepSeek V3.2 Reasoner | 71.6 / $0.16 | 25.0 / $0.57 | 53.6 / $0.12 | 50.3 / $0.06 | 27.9 / $0.19 |
| DeepSeek V4 Pro | 73.2 / $0.04 | 12.5 / $0.16 | 68.1 / $0.04 | **12.7** / $0.16 | 36.8 / $0.37 |
| GLM 5.1 | 75.0 / $1.54 | 37.5 / $5.31 | 70.2 / $0.76 | 67.3 / $0.47 | 41.2 / $6.92 |
| Kimi K2.6 | 74.6 / $0.67 | 25.0 / $1.52 | 70.4 / $0.33 | 74.5 / $0.42 | 41.2 / $0.64 |
| MiniMax M3 | 76.4 / $0.17 | 25.0 / $0.62 | 81.1 / $0.11 | 66.7 / $0.35 | 36.8 / $0.35 |
| GPT-5.5 | 78.2 / $1.52 | 43.8 / $5.56 | 83.4 / $0.92 | 86.1 / $0.74 | 38.2 / $2.81 |
| Claude Fable 5 | 95.8 / $1.43 | 62.5 / $12.49 | 91.9 / $1.47 | 84.2 / $7.91 | 70.6 / $4.39 |

GAIA 12.7 for V4 Pro is far below V3.2. GUESS: a fault in the harness or the route, not the model. The files hold only pass or fail.
Lesson: one integration fault can hide a good model.

## 4. Findings: goose

- **The tool router is gone.** A search for router code and settings finds nothing at `2c15ebd`. What is left: the user turns
  extensions on or off, or uses code mode. So goose does not support the idea "a model picks the tools first". DOCUMENTED.
- **Code mode** (`agents/platform_extensions/code_execution.rs`): 3 tools: list functions, get details, run JavaScript. The docs advise it
  for 5 or more extensions, not for simple tasks. MEASURED by goose (`evals/harbor/README.md`, Sonnet 4.6, Terminal-Bench 2, 89 tasks,
  **one trial**): 57.3 % against 50.6 %. That is 0.9 standard errors, so it can be chance.
  A second goose claim, 30 % fewer tokens, comes from one bug fix.
  For DeepSeek the data disagree: -2.9 points on 0910 (section 2.1). Report 20 lists a gain for 1214 in four small tests (82.6 to 89.4 %). We have
  `RT/codemode.py`, hidden behind `search_tools`. Keep it for many small reads. Do not make it the default.
- **Tool shim** (`providers/toolshim.rs`, 2,231 lines): a second model reads the text and extracts the tool call. It is for local models
  without tool calls. The blog of April 2025 names DeepSeek R1 and V3. It is not useful for 1214. Do not copy it.
- **Reply with thinking only** (`agents/state_machine/ops_thinking_recovery.rs`): up to 3 times "You did some thinking but did not produce an
  answer. Please continue." Not when the output limit was the cause. We ask once per run (`RT/loop.py:1599`, `state.nudged` is never
  reset). A long run that has this fault twice ends without an answer. OpenHands issue 7717 (2026-12-22) shows it on
  V4.1 Flash behind a proxy: 4 replies in a row with about 60,000 characters of thinking and no text. REPORTED.
- **Turn budget in the context** (`agents/moim.rs`): from half of the limit on, the model sees "31/60 used". The text is stored, so the cache
  stays valid. We tell it once at 80 % (`WRAP_UP_SHARE`). No measured effect. OpenHands closed a similar PR (7309): 0 of 6
  against 6 of 6 tests in one task, and the repeat did not confirm it.
- **Auto effort** (`ops_auto_effort.rs`): a small decision model picks the effort per user message. Optional, no numbers.
- **Repetition check** (`tool_monitor.rs`): after N identical calls it **denies** the call and the run goes on. This is softer than a stop.
- **Recipes** (`ops_retry.rs`): shell commands check the result. If a check fails, goose resets the conversation to the start and tries again.
  Our automations have no such check (search for `success_check` in `RT/automations.py`: no hit).
- **DeepSeek format:** goose puts `reasoning_content` on every assistant message with tool calls. It also joins calls that were split into
  several messages back into one (`formats/openai.rs`, `merge_split_tool_call_messages`).
- **Test tool:** `evals/harbor/` runs goose, OpenCode, Pi and others in Harbor and compares pass rate, tokens and cost.

## 5. Findings: Letta Code and skills

- **Skill learning, MEASURED by Letta** (2025-12-02, Sonnet 4.5, Terminal-Bench 2.0, 89 tasks): +9 points with skills made from the runs,
  +15.7 points when the maker also saw the test output. 15.7 % less cost. Limit: the skills came from the same tasks that were tested.
  So this shows memory of a task. It does not show learning for new tasks.
- **SkillsBench, MEASURED, not from Letta** (arXiv 2602.12670v4, 87 tasks, 3 trials):

| Configuration | No skills | With hand-written skills | Self-written before the task |
|---|---|---|---|
| OpenHands + DeepSeek V4 Flash | 27.5 | **44.7 (+17.2)** | not tested |
| OpenHands + DeepSeek V4 Pro | 26.9 | **50.1 (+23.2)** | not tested |
| Claude Code + Opus 4.7 | 43.0 | 61.2 | 8.1 points **below** no skills |
| Codex + GPT-5.5 | 46.8 | 66.5 | 11.3 points below |
| Gemini CLI + Gemini 3.1 Pro | 36.0 | 60.8 | 11.5 points below |

  Skills with at most 3 modules beat long ones. The reasons for the bad self-written ones: the agent never finds them, writing them takes
  work away from the task, or the text is wrong and sounds sure.
- Vals: 0910 is first of 39 on SkillsBench, 69.8 with skills and 61.7 without (MEASURED, 2026-09-10).
- **Our design:** `RT/background_review.py` runs after 10 model rounds, only when the run ended as `finished` (`executor.py:7952`).
  The prompt says: do not write down an unresolved failure. `DirectSkillSink` writes the skill at once. "Finished" does not mean
  "right" (report 17). This is not the same case as SkillsBench, because our skill comes after the work. But Letta's data say
  that the result of the task is a very useful input, and we do not give it.
- **Memory blocks:** I found no measured effect. The reflection prompt (`src/agent/subagents/builtin/reflection-v2.md`) has two good limits:
  one skill change per run at most, and no skill if there is doubt.
- New rule in `maintaining-core-memory/SKILL.md`: a repeated correction does not get a second rule. It gets a short example
  "Not: ... Instead: ..." under the existing rule. Provenance goes into the commit message. No measured effect.
- Letta uses V4.1 Flash as the cheap reader when it fills a new memory (`initializing-memory/SKILL.md:129`). The user's own model writes.
- `reflection-arena.ts`: two models write the same reflection, the user picks one. This is a cheap way to collect preference data.

## 6. What to copy

Effort: S = hours to 1 day, M = days. "Checked" = I read the named file of ours.

| # | Idea | Source | Our file | Our status (checked) | Expected effect on DeepSeek | Effort | Priority | Licence |
|---|---|---|---|---|---|---|---|---|
| 1 | Stop useless repetition. Same call and same error: 3rd time a note with the error text, from the 5th on refuse to run it and say why. Also find A-B-A-B with equal results. A changed result resets the count (job polling) | `stuck_detector.py`, goose `tool_monitor.rs` | `RT/loop.py` `_track_call` | PART: notes at 3, 5, 8, never blocks, ignores the result | stops chains like the 17 `dashboard` calls | S | P1 | MIT, Apache-2.0 |
| 2 | Use mini-swe-agent as control: 1214 on the same host, same tasks, against our agent. Harbor as runner | `evals/harbor/`, mini-swe-agent | `agents/bench` (speed only) | MISSING | shows if our layers help at all. Section 6 of report 04 has the sample size | M | P1 | Apache-2.0, MIT |
| 3 | Small tool set for shell and code tasks, tested against today's 16. Declare `edit_file` in that set | section 2 | `RT/tool_search.py` `CORE_TOOLS`, `RT/tools.py:641` | MISSING | 0 to 5 points on shell tasks (0910 data), fewer tokens | S to build, M to test | P2, after #2 | idea |
| 4 | Gate for self-written skills: only after a run with a checked result (tests, goal judge, user said yes), one change per run, "no skill" if in doubt. Give the reviewer the result | SkillsBench, Letta reflection-v2 | `RT/background_review.py`, `RT/skill_manage.py` | PART: `finished` runs only, prompt rule, injection and secret scan. No check of the result | lowers the risk of wrong skills. The size for our case is unknown | S | P2 | Apache-2.0 for the prompt |
| 5 | Write more good skills by hand, at most 3 modules each, for our main tasks. Test each with and without | SkillsBench | `agents/skills/builtin` | PART: skills exist, no paired test | largest measured gain here: +17 on V4 Flash | M | P1 | own text |
| 6 | Arguments: decode stringified arrays and objects, handle `["integer","null"]`, escape control characters. Unknown field: ignore it only for read-only tools. For other tools return an error with the valid fields. Unknown tool: name the nearest one | OpenHands `agent/utils.py`, goose `json.rs` | `RT/registry.py` `_coerce_args`, `RT/pai/tools.py` `ANY_ARGS` | MISSING, tested | saves one round per case. Rare on 1214 | S | P2 | MIT, Apache-2.0 |
| 7 | Thinking-only reply: up to 3 tries, reset after a good turn | `ops_thinking_recovery.rs` | `RT/loop.py:1599` | PART: once per run | long runs do not end empty. Not seen in our logs | S | P2 | Apache-2.0 |
| 8 | Reply cut by the output limit: one retry with "be concise, think briefly, make one call" | mini-swe-agent `swebench.yaml` | `RT/loop.py:1591` | MISSING: the run ends as finished | saves long runs (see report 16, item 3) | S | P1 | MIT |
| 9 | Subagents only for independent parts. Report their share of the cost per run | section 2.2 | `RT/subagents.py` | PART: limits exist (4 at a time, 40 steps, 300,000 tokens per child) | lower cost, no known loss | S | P3 | idea |
| 10 | Shell checks for the result of an automation, with one clean retry | goose recipes | `RT/automations.py` | MISSING | finds false "done" in scheduled runs | M | P2 | Apache-2.0 |
| 11 | Compaction: do not summarise a range that holds only summaries. Refuse if it frees less than 10 %. After a failure retry with shorter events | OpenHands condenser | `RT/context.py` | NOT CHECKED in detail, report 20 owns it | fewer useless summary calls | S | P3 | MIT |
| 12 | Test at the proxy: images and `reasoning_content` of a request arrive in the upstream body | `image_delivery.py` | `api_server` | MISSING for reasoning (report 16) | finds silent loss | S | P1 | MIT |
| 13 | Error labels for our run statistics | `critic/impl/api/taxonomy.py` | telemetry | MISSING | better data for later work | S | P3 | MIT |
| 14 | Memory: a repeated correction adds an example, not a new rule | Letta `maintaining-core-memory` | `RT/memory_files.py` prompt | NOT CHECKED | GUESS: helps a small model to apply a rule | S | P3 | Apache-2.0 |

Do not copy: the text converter for tool calls, the tool shim, a model that selects tools first, the trained critic, the
`security_risk` field, code mode as the default, the DeepSeek name table of OpenHands.

## 7. Where this contradicts our design

1. We treat many ready-made tools as help. For shell work on 0910 they did not help.
2. We hide `edit_file` but declare `python`, `list_dir` and `read_document`. No data supports this split.
3. Our repeat guard trusts advice. Our own logs show that the model ignores it.
4. Skills are written at once, and the only gate is a normal end of the run. The best data say that unchecked skills can hurt.

## 8. Open questions and limits

- No source tests 1214 with 1 tool against many tools in the same harness. All tool-count data are 0910 or other models.
- The benchmarks have no mail, calendar, browser or long chat. They say little about the personal agent part of our product.
- Artificial Analysis: I read page data, not a public API. The numbers can change. The GLM rows are self-hosted by them.
- OpenHands Index: the site itself did not load. I used its result files. I have no reason for the GAIA value of V4 Pro.
- DeepSWE blog ("mini-swe-agent beats Claude Code and Codex", mini-swe-agent README): the page did not give me its text. REPORTED only.
- goose: the GitHub API limit stopped my search for DeepSeek issues. I read only the code and the blog.
- The clones are shallow. "New since November" comes from release notes and PR texts for OpenHands. For goose and Letta it means
  "not in our earlier document".
- SWE-agent itself: its README sends new users to mini-swe-agent. I found no DeepSeek code apart from one changelog line.
- The binomial errors are my own estimate. A paired test needs the raw runs.
- Local data and scripts: `_scratch/deepseek-research/11/` (not in git).
