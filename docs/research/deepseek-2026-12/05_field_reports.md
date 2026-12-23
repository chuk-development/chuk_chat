# 05 Field reports: how agents fail on DeepSeek V4 and V4.1 Flash

Date: 2026-12-23 (CHAT-424). Code read: `chuk_chat` fef7a74a8 plus the open edits of that day, `api_server`
6b2f514 plus open edits. `RT/` = `agents/runtime/src/chuk_agents_runtime/`.

Marks: MEASURED = the source (or we) published counts. DOCUMENTED = official docs or code. REPORTED = a user
says so. GUESS = our inference. An issue is a user report, also when it has numbers.
Versions: "0731" = V4 Flash 0731. "V4.1" = the September weights. "1017" and "1214" = the later V4.1 Flash weights.
Many reports say only `deepseek-v4.1-flash`. Before 2026-10-17 that is V4.1. Later it can be 1017 or 1214.

## 1. Result

1. **Two failures end a run without an error:** tool-call markup (DSML) that arrives as text, and a loop of short
   phrases in the thinking. Both start mostly in long sessions with many tools. We have no guard for either.
2. **Loop text in replayed thinking feeds the next loop.** `api_server` starts to forward `reasoning_content` now
   (open edit). Ship a loop filter with it, or a bad turn stays in the history.
3. **The host decides more than the model.** The same requests looped 8/32 times on one host and 0/32 on another.
   Relace lost long tool arguments of 1214 in 7 of 9 calls and still returned HTTP 200.
4. **1214 has a defect of its own:** very short prompts without thinking give broken text (21/25, against 0/25 on 1017).
5. **1214 is better in long tool work than 1017:** more parallel calls, half the input tokens, 15 points more solved
   tasks in one benchmark. Effort `low` gave the same defect rating as `max` on 22 of 24 patches.
6. One tool with many actions is a trap for V4.1 and 1017: the model sent `delete` when it meant `patch`.
7. Our own runs (report 17: 129 runs, all on 1017) show 0 leaked calls and 0 "I will now …" endings. Loops were not
   counted there. So the guards are cheap insurance for long and unattended runs, not a repair of a fault we see today.
8. We found no DeepSeek-specific browser failure data. Reddit and Linux.do blocked our reader.

## 2. Catalogue of failure modes

### 2.1 Tool-call markup arrives as text

Symptom: the answer holds `<｜DSML｜ calls>…`, `finish_reason` is `stop`, `tool_calls` is empty. The tool never runs.
The harness thinks that the task is done.

| Model | Host | How often | Source | Mark |
|---|---|---|---|---|
| V4.1 | own vLLM 0.35 | 5 of 29,606 responses (0.017 %), 4 of 100 sessions | [vllm#73872](https://github.com/vllm-project/vllm/issues/73872), 2026-12-12 | MEASURED |
| V4 / V3.2 | SGLang | about 0.2 % of assistant turns | [sglang#40236](https://github.com/sgl-project/sglang/issues/40236), 2026-09-18 | MEASURED |
| V4 Flash | aggregator | 1 of 944 scheduled runs; the job was marked successful | [hermes#119261](https://github.com/NousResearch/hermes-agent/issues/119261), 2026-10-25 | MEASURED |
| V4.1 | OpenCode Go | 37 bad turns next to 2,356 good calls in one session | [oh-my-pi#15178](https://github.com/can1357/oh-my-pi/issues/15178), 2026-10-10 | MEASURED |
| V4.1 / 1017 | OpenCode Go | up to 59 messages in 16 sessions; bad at 100k to 175k tokens and 20+ tools, clean at 9k and 21k | [opencode#66088](https://github.com/anomalyco/opencode/issues/66088), 2026-11-24 | MEASURED |
| V4 Flash | Cline gateway, no DSML parser | about 1 of 4 streams with tools | [cline#13348](https://github.com/cline/cline/issues/13348), 2026-08-18 | MEASURED |
| 1017 | Fireworks | repeated, other tokens: `<\|tool_calls_cbegin\|>`; no raw stream captured | [oh-my-pi#16255](https://github.com/can1357/oh-my-pi/issues/16255), 2026-10-18 | REPORTED |

Causes:
- The host has no parser, or the parser falls through on a broken block (vllm#73872, sglang#40236). DOCUMENTED.
- The spelling changes: one or two bars, with or without a space, `calls` or `tool_calls`. OpenClaw missed the
  double bar ([#128858](https://github.com/openclaw/openclaw/issues/128858)) and later `calls`
  ([#159665](https://github.com/openclaw/openclaw/issues/159665)). DOCUMENTED.
- The harness itself teaches the text form. OpenCode wrote old calls as `[Assistant tool call]: name(args)` in its
  summary, and the model copied it ([opencode#58027](https://github.com/anomalyco/opencode/issues/58027), V4 Pro). REPORTED.
- A complete call can also stay in the thinking while the text is a placeholder
  ([pi#9614](https://github.com/earendil-works/pi/issues/9614), V4.1). One gateway produced only fake calls with
  invented results ([cline#15003](https://github.com/cline/cline/issues/15003), V4.1). REPORTED.

Fixes that worked:
- OpenClaw parses a complete block into a real call: `packages/ai/src/transports/openai-completions-dsml.ts` and
  `deepseek-dsml-grammar.ts` (MIT, read at 7eb29921ca). It accepts all spellings above.
- oh-my-pi tells the model "Nothing ran: this tool call was written as text". The next call was correct, but the
  fault came back later in the same session (#15178).
- Pi says that this is the task of the host and offers a small extension
  ([pi#12402](https://github.com/earendil-works/pi/issues/12402)).

**Ours: MISSING.** `RT/loop.py:1620` takes the text of a turn without calls as the final answer. No file in the
runtime or in `api_server` knows `DSML` (grep, 2026-12-23). `RT/think_scrubber.py` handles only `<think>` and `<reasoning>`.
Do not execute such text: our agents read mail and web pages, and a page can hold the same markup. Store nothing, tell
the model that nothing ran, and ask again at most two times. This is a check on protocol tokens, not on phrases.

### 2.2 Loops of short phrases, mostly in the thinking

Symptom: "Let me run. OK. Now. Go." or "好。执行。" repeats until the output cap. No call and no answer follows.

| Model | Host | How often | Source | Mark |
|---|---|---|---|---|
| 1017 | vLLM on GB300 | 8 of 32 replays of loop-prone contexts; 0 of 32 on another provider | [vllm#62935](https://github.com/vllm-project/vllm/issues/62935), 2026-10-21 | MEASURED |
| V4.1 | vLLM, production | 69 % of replays of hard cases hit the 32k cap | [recipe#24](https://github.com/deepseek-ai/deepseek-recipe/issues/24), 2026-10-19 | MEASURED |
| 1017 | same cases, 3 hosts | 23 %, 22 % and 0.2 % | same | MEASURED |
| 0731 | 3 stacks | 6/6, 2/6 and 4/6 on one fixed 240k conversation | [HF 0731 #58](https://huggingface.co/deepseek-ai/DeepSeek-V4-Flash-0731/discussions/58), 2026-08-14 | MEASURED |
| V4.1 | OpenCode Zen | 5,867 to 6,699 repeats of one phrase in 3 dead sessions | [opencode#55584](https://github.com/anomalyco/opencode/issues/55584), 2026-10-15 | MEASURED |
| V4.1 | direct API against a gateway | direct clean, gateway loops, same sessions | [opencode#51839](https://github.com/anomalyco/opencode/issues/51839), 2026-09-28 | REPORTED |

We found no counted loop report for 1214. One user says that `low` on 1214 "can get stuck in loops"
([HN 51025385](https://news.ycombinator.com/item?id=51025385)). REPORTED.

What starts it:
- Long tool sessions. First loops came at 92k to 350k tokens (0731) and 200k to 362k (V4.1). Length alone is not the
  cause: 171k tokens of filler text gave a normal answer
  ([hermes#121070](https://github.com/NousResearch/hermes-agent/issues/121070)). MEASURED.
- **Its own old loops.** On one vLLM host, 68 % of the turns between 170k and 300k had filler after the first one,
  98 % after 300k. DeepSeek's own API got the same filler planted at 150k. It copied it for 1 to 4 turns and then
  recovered (vllm#62935, 2026-11-26). MEASURED.
- Temperature 0 ([qwen-code#9765](https://github.com/QwenLM/qwen-code/issues/9765), V4 Flash). REPORTED.
- More effort raised stalls on V4.1 (recipe#24). MEASURED.
- A bad host build. Speculative decoding broke 1017 in one setup ([vllm#62417](https://github.com/vllm-project/vllm/issues/62417)),
  but vllm#62935 looped without it. MEASURED.

Fixes that worked:

| Fix | Result | Mark |
|---|---|---|
| Remove loop text from the replayed history, keep one copy of each sentence | took 1k to 8k characters out per request and stopped the escalation in live sessions (0731, HF #58) | MEASURED, one site |
| Thinking budget of 4,000 tokens on the host | 33 of 34 hard steps finished in time, before 5 of 34 (V4.1, recipe#24) | MEASURED |
| `frequency_penalty` 0.2 | repeats 5 to 0 of 100, but quality 84 against 91 (V4.1, recipe#24) | MEASURED |
| Cut the stream, drop the turn, ask again | oh-my-pi `packages/ai/src/utils/thinking-loop.ts` (MIT); tuned on 13.5k normal thinking blocks without a false alarm (all models) | DOCUMENTED |
| A new user message | breaks the loop; stop and resume does not (opencode#55584) | REPORTED |

The oh-my-pi limits: a unit up to 60 characters with 4 repeats over 180 characters; a longer unit with 3 repeats over
1,024 characters. In HF #58 a turn is bad when one sentence of up to 80 characters comes 8 times or more and repeats are 40 % of all sentences.

**Ours: MISSING.** `RT/pai/events.py` counts the thinking characters and does not look at them. The repeat guard
(`RT/loop.py:524`) sees tool calls only. A loop ends at `max_tokens` 32,768 (`RT/backend.py:76`), then the run ends without
an answer (`RT/loop.py:1591`). `RT/pai/convert.py:110` replays all stored thinking for DeepSeek.
Temperature is not set by us (`RT/pai/model.py:151`). That is right.

### 2.3 `reasoning_content` errors

| Symptom | Model, host | Cause and fix | Source |
|---|---|---|---|
| 400 "must be passed back" | V4.1, DeepSeek API and gateways | A tool-call turn came back without its thinking. Send it back | [openclaw#194555](https://github.com/openclaw/openclaw/issues/194555), [cline#14965](https://github.com/cline/cline/issues/14965) |
| The same 400, only sometimes | V4.1, OpenCode Go | The gateway fills in the thinking by call id. It fails when its store lost the id | [opencode#58064](https://github.com/anomalyco/opencode/issues/58064) |
| 9 errors in 144 runs | `deepseek-flash`, Pydantic AI | A **text** turn without thinking gets no field. Only tool-call turns are filled | [pydantic-ai#11476](https://github.com/pydantic/pydantic-ai/issues/11476), open |
| Sends `""`, gets 400 | V4 Flash, DeepSeek API | The empty string was refused | [oh-my-pi#20728](https://github.com/can1357/oh-my-pi/issues/20728) |
| "reasoning unavailable" in every trace | V4.1 | A placeholder was sent as thinking and the model copied it. Never send filler text | [oh-my-pi#15168](https://github.com/can1357/oh-my-pi/issues/15168) |
| Thinking appears as text | V4 Pro, Azure | Only a closing `</think>` arrives | [pydantic-ai#12332](https://github.com/pydantic/pydantic-ai/issues/12332) |

One user also blames missing thinking for endless re-checks (HF V4.1 #39, below). That is opinion, but report 18
measured 72 more thinking tokens in the next step without it (1214, one host).

**Ours: PARTIAL.** The runtime sends it (`RT/pai/model.py:163`, `RT/loop.py:1227`). The committed route deletes it
(`api_server/routers/ai/openai_compat.py`, 6b2f514). An open edit forwards it when `tools` are set. After a 400 or 422
it retries once without it (`multiplex.py:3631`). That retry also covers the text-turn case above. Our Pydantic AI
2.51 has the same gap as pydantic-ai#11476 (`models/openai.py:1659`). `RT/think_scrubber.py` removes a lone `</think>`
only on the old path; the Pydantic AI stream does not use it.

### 2.4 The run stops early or gives nothing

- **The answer is written into the thinking, the text is empty.** V4 Flash, DeepSeek API, 3 times in one session; a
  retry worked each time ([pi#9266](https://github.com/earendil-works/pi/issues/9266)). SGLang saw the same with 1017 when
  `</think>` is missing ([sglang#48561](https://github.com/sgl-project/sglang/issues/48561)). MEASURED (small).
  **Ours: DONE** once per run: `RT/loop.py:477` and `:2777`. The second empty turn ends the run.
- **The model says "I will now …" and stops.** On one router, 3 % to 13 % of 1017 turns were text without a call.
  This count includes real final answers ([kilocode#16395](https://github.com/Kilo-Org/kilocode/issues/16395)). REPORTED.
  **Ours: PARTIAL**, and report 17 found 0 cases. `RT/answer_check.py` checks only runs with web tools. Goal mode has a
  judge. Do not match phrases.
  Use structure: an open todo item, or no tool call at all in a scheduled run.
- **The stream ends without `finish_reason`.** 6.3 % to 8.6 % of calls in three sessions on OpenCode Go
  ([opencode#57033](https://github.com/anomalyco/opencode/issues/57033), 2026-10-19). MEASURED. A later test of 42
  requests each did not show it on the gateway or on the DeepSeek API, so it comes and goes.
  **Ours: DONE.** `api_server` marks it `upstream_interrupted` (`multiplex.py`, "ended without [DONE]") and the loop retries.
- **The stream goes silent and stays open** ([oh-my-pi#9741](https://github.com/can1357/oh-my-pi/issues/9741), V4 Flash,
  about 90 aborted turns in 2 months). **Ours: PARTIAL.** `api_server` has a 30 s read timeout. Keep-alive comments reset
  it (GUESS from the code). The loop drops its own timer after the first event (`RT/loop.py:1781`).
- **The output cap cuts a call or eats the answer.** 1214 used 41k to 50k thinking tokens in one-shot builds and hit a
  64k cap once in three ([HF 1214 #41](https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1214/discussions/41)). MEASURED.
  A retry with the same cap fails again ([hermes#110126](https://github.com/NousResearch/hermes-agent/issues/110126)).
  **Ours: MISSING.** Our cap is 32,768. `length` ends the run with no retry (`RT/loop.py:1591`, `:1676`).

### 2.5 Wrong tool, wrong action, lost arguments

- **`delete` in place of `patch`.** Hermes `skill_manage`: `write_file` failed 20 of 20 times (V4.1), all became `delete`.
  Flat tools with required fields: 59 of 60 right ([hermes#145063](https://github.com/NousResearch/hermes-agent/issues/145063)).
  1017 deleted a real skill 3 times in a week ([#146048](https://github.com/NousResearch/hermes-agent/issues/146048)). MEASURED.
  Error texts taught the model how to pass the guard ([#137448](https://github.com/NousResearch/hermes-agent/issues/137448)).
  **Ours: AT RISK.** `RT/skill_manage.py:422` has one schema for six actions and no required field. A delete goes to an
  archive (`:296`), so nothing is lost. Report 18 did not see this fault on 1214 with a simple action field (74/75).
- **The last optional field wins.** With a strict grammar on vLLM, V4.1 sent `query` again and again, although its
  thinking said `locations`. Put `action` first or make all fields required
  ([vllm#65173](https://github.com/vllm-project/vllm/issues/65173)). REPORTED, one site.
  **Ours: DONE** where it matters: `action` is the first field in `skill_manage` and `dashboard`.
- **Relace drops or renames long fields.** 1214: 7 of 9 calls broken, Fireworks 0 of 3. V4.1: 4 of 4, Morph 0 of 5.
  HTTP 200 and `finish_reason: tool-calls`, so no failover starts. Short calls are fine, so a quick host test passes
  ([vercel/ai#26298](https://github.com/vercel/ai/issues/26298), 2026-12-16, open). MEASURED.
  **Ours: AT RISK.** `api_server/model_info/profiles.py:73` still names `relace/fp4` first. Report 03 says that this
  host is gone, but `relace/prime` is still in the catalogue.
- **Arguments wrapped in `{"arguments": {…}}`.** SGLang fixed it ([#38924](https://github.com/sgl-project/sglang/issues/38924));
  vLLM streaming has an open bug ([#71135](https://github.com/vllm-project/vllm/issues/71135)). DOCUMENTED.
  **Ours: PARTIAL.** `RT/registry.py` (`argument_problem`, open edit) now names the fields, so the model can repair the call.
  We do not unwrap. A nested value that arrives as JSON text is parsed now (`_coerce_one`, open edit).

### 2.6 Repeated calls and work without an end

- A one-line config edit took 33 to 50 turns. The edit was 3 % of the tokens; most turns checked things again
  ([HF V4.1 #39](https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash/discussions/39), 4 runs). MEASURED.
- 1214 at `low` spent 30 minutes and 8.4 M tokens on one photo question and was wrong
  ([HN 51025203](https://news.ycombinator.com/item?id=51025203)). REPORTED.
- Rotating calls (A, B, C, A, B, C) pass a guard that looks only at equal neighbours: about 200 calls in 87 minutes
  ([opencode#59339](https://github.com/anomalyco/opencode/issues/59339), model not named). REPORTED.

**Ours: PARTIAL.** `RT/loop.py:524` warns at 3, 5 and 8 equal calls in a row and never stops. It resets on any other call
(`:2215`), so a rotation is not seen. The step limit and the wrap-up note at 80 % (`RT/loop.py:485`) are the only real end.

### 2.7 Failed edits

- V4 Flash with a special edit language: 24.5 % of 832 edit calls failed. With plain old/new text: 0 of 1,349
  ([oh-my-pi#9717](https://github.com/can1357/oh-my-pi/issues/9717)). MEASURED.
- In a small test on 0731, plain replace needed 0 retries; the special language needed 3
  ([oh-my-pi#10504](https://github.com/can1357/oh-my-pi/issues/10504)). MEASURED (4 tasks).

**Ours: DONE.** `RT/file_edit.py` uses exact old/new text. `apply_patch` is a second format (`RT/file_patch.py`). We found
no field data that says it helps DeepSeek.

### 2.8 One bad message blocks the session

| Trigger | Source | Ours |
|---|---|---|
| NUL byte in a tool result, 400 on every later turn | [opencode#58354](https://github.com/anomalyco/opencode/issues/58354), [#71450](https://github.com/anomalyco/opencode/issues/71450) | MISSING: tool rows are stored as they are (`RT/registry.py:26` cleans only error texts) |
| Literal `<｜deepseek_image｜>` in any text (vLLM hosts) | [hermes#149807](https://github.com/NousResearch/hermes-agent/issues/149807), V4.1 | MISSING: `RT/untrusted.py:107` blocks only our own tags; `RT/memory.py:280` does not know the wide bar |
| Host without image support, 1214 rollout | [opencode#71197](https://github.com/anomalyco/opencode/issues/71197) | PARTIAL: pictures go only to vision models, but a refusal is not retried without them |
| `content: null` without calls, 1214 on Bailian | [openclaw#230044](https://github.com/openclaw/openclaw/issues/230044) | DONE: `openai_compat.py` drops empty turns |
| "accepts at most 1048576 combined input and output tokens" | [opencode#75673](https://github.com/anomalyco/opencode/issues/75673), 1214, 2026-12-23 | MISSING: `RT/model_retry.py:185` and `api_server/chat/upstream_errors.py:26` do not match this text. MEASURED: we ran both patterns |
| Empty 400 read as "too long", history destroyed | [pi#9482](https://github.com/earendil-works/pi/issues/9482) | DONE: we need a code or a clear text. But a 400 is never retried (`RT/model_retry.py:152`) |

### 2.9 Late instructions, language, over-long thinking

- **Contradictions in the prompt.** Senpi read 16,114 messages of V4.1 or 1017. When two rules disagreed, the model
  followed one and dropped the other. The team removed the conflicts and capital-letter emphasis
  ([senpi#7100](https://github.com/code-yeongyu/senpi/issues/7100)). The effect was checked with two runs per arm only,
  so the gain is not proven. **Ours: OPEN.** `RT/prompt.py:48` says "Do one step at a time". Line 49 says "Call
  independent tools in the same round". This works against the best new skill of 1214.
- **Wrong language.** One user found Chinese in 2 of 778 answers of 1017
  ([HN 50894288](https://news.ycombinator.com/item?id=50894288)); others see it more often. Some cases are host bugs, for
  example mixed scripts from a double-counted expert ([sglang#55799](https://github.com/sgl-project/sglang/issues/55799)).
  **Ours: DONE** in the prompt (`RT/prompt.py:89`). Report 17 found 0 of 37.
- **Thinking off is not "thinking hidden".** V4 Flash wrote its plans into the answer, 515 times in two days, until
  thinking was on again ([hermes#80833](https://github.com/NousResearch/hermes-agent/issues/80833)). MEASURED.
- **Silent work.** With thinking on, V4.1 writes no text next to its calls. One prompt line changes it (3.1).
  **Ours: DONE** for the first turn (`RT/loop.py:1965`). Our prompt asks for few messages on purpose.
- **1214 checks its work in a weak way.** It wrote throwaway tests in 14 of 14 features and kept them in 2. It often tests
  with input that it made itself ([stet.sh](https://www.stet.sh/blog/deepseek-v4-1-flash-1214-three-releases), 2026-12-22,
  24 tasks). MEASURED.

### 2.10 Cache misses

| Cause | Numbers | Source | Ours |
|---|---|---|---|
| The gateway changes the backend | a full miss 47 s after a hit of 29k tokens | [opencode#66067](https://github.com/anomalyco/opencode/issues/66067) | PARTIAL: we pin a host, but send no thread key (`openai_compat.py` has no `chat_session_key`) |
| Subagents share the key of the parent | hits fell from 97.4 % to 7.0 % after 9 children started | [opencode#61556](https://github.com/anomalyco/opencode/issues/61556) | Give each child its own key when we add keys |
| Effort changes inside a thread | the effort line is at token 0, so the full prefix is lost | [oh-my-pi#23358](https://github.com/can1357/oh-my-pi/pull/23358), 1214 | OPEN: keep one effort per thread. A later system line kept 97.9 % on a local engine |
| Tool list or cut length changes | 87 % fell below 20 % | [openclaw#104390](https://github.com/openclaw/openclaw/issues/104390) | DONE: stable list and stepwise cuts (`RT/pai/tools.py`, `RT/context.py`) |
| A cleanup on a guessed expiry time | cache alive for 85 to 90 minutes, cut at 30 | [hermes#163357](https://github.com/NousResearch/hermes-agent/issues/163357) | CHECK: `idle_drop_seconds` is 1,800 (`RT/context.py`). It saves tokens but breaks a live cache |

### 2.11 1214 only: very short prompts

With thinking off, "count from 1 to 20" was wrong in 21 of 25 answers of 1214 and in 0 of 25 of 1017, on the same host. A
second host gave 6/12 against 0/12 ([HF 1214 #27](https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1214/discussions/27)).
Another team saw the fault rate for 5-token prompts rise from 0-8 % to 67-84 % per day after the change to 1214. Taking the
first token away on the server fixed it ([sglang#58440](https://github.com/sgl-project/sglang/issues/58440)). MEASURED.
The fault sits within about 130 tokens of the start. Thinking helps but does not cure it (12 of 20 greetings still bad).
A normal system prompt of 87 to 197 tokens removed it in all 18 trials.
**Ours:** agent prompts are far longer, so they are safe. Side jobs run on 1017 with effort `none`
(`RT/backend.py:642`). Before a move to 1214, look at short side prompts. `INTERIM_PROMPT` (`RT/agent_message.py:119`) has
no system prompt and is about 150 tokens (our estimate), so just over the limit. Host checks with "hi" will judge 1214 wrongly.

### 2.12 Browser tasks

- `browser-use` turned images off for every DeepSeek name. A test showed that `deepseek-flash` reads images and V4 Pro
  does not ([PR 5873](https://github.com/browser-use/browser-use/pull/5873), 2026-09-22). MEASURED.
- A forced tool choice gives 400 in thinking mode, so runs at the step limit ended without a result
  ([PR 6453](https://github.com/browser-use/browser-use/pull/6453)). **Ours: DONE.** We never force a tool; the last step
  has no tools (`RT/loop.py`, `_wrap_up`).
- In one test, 1214 with computer use needed 2 min 43 s for one mouse stroke ([juejin](https://juejin.cn/post/7720599369592619059)). REPORTED,
  second hand.
- Stagehand and playwright-mcp have no DeepSeek failure report that we could find. Reports 14 and 15 have more.

### 2.13 Long prefix before the message

DeepSeek's API served requests with `[cron:…]` at the start of the user message from a slow queue: 10 to 18 s against 0.6 s,
only under load (V4 Flash, [openclaw#121953](https://github.com/openclaw/openclaw/issues/121953)). MEASURED on one day.
**Ours:** we write `[automation <id> fired: …]` (`RT/automations.py:1243`). The tested pattern was only `[cron:`. We do not use
the DeepSeek API directly. No action.

## 3. Settings and prompt lines

### 3.1 Backed by numbers

| Setting or line | Evidence | Model |
|---|---|---|
| Effort `low` for clear tasks, `max` to explore unknown code | 22 of 24 patches with the same defect rating, at 54 % of the cost | 1214, stet.sh |
| Do not set temperature 0 | loops, gone with the default | V4 Flash, qwen-code#9765 (REPORTED) |
| Plain old/new text edits | 0 against 24.5 % failed calls | V4 Flash, oh-my-pi#9717 |
| One tool per destructive action, needed fields required | 59/60 against 0/20 | V4.1, hermes#145063 |
| "Before each tool call, write one brief sentence in your visible reply telling the user what you are about to do." | text appears next to the call; one before/after check each in two harnesses | V4.1, [opencode#73101](https://github.com/anomalyco/opencode/issues/73101), [openclaw#197253](https://github.com/openclaw/openclaw/issues/197253) |
| State the output format in the user turn | 0/10 broken against 21/25 | 1214, short prompts only |
| New system text later in the history, not in the first message | 6,528 cached tokens against 3,200 | `deepseek-flash`, DeepSeek API, [pi#12658](https://github.com/earendil-works/pi/issues/12658) |

### 3.2 Opinion only

- "A small prompt and few tools are better." Many say it. Report 18 saw no wrong tool with 60 tools on 1214.
- "Repeat the rules on every turn" (HN 50918089). No numbers.
- "Compact at 120k tokens" (hermes#121070). One user. Another user shows that an early compaction costs more than it
  saves at a 99 % hit rate ([hermes#125235](https://github.com/NousResearch/hermes-agent/issues/125235)).
- "1017 / 1214 got dumber." Always without a controlled test.
- "Use medium, low fails" for 1214 (HN 51025385). This contradicts stet.sh.

## 4. What to copy

| # | Idea | Source | Our file | Status today | Expected effect | Effort | Prio | Licence |
|---|---|---|---|---|---|---|---|---|
| 1 | Loop breaker on the live thinking and text: cut, do not store, note, ask again; second hit goes to the fallback model | oh-my-pi `thinking-loop.ts`; hermes `agent/repetition_guard.py` | `RT/pai/events.py`, `RT/loop.py` `_stream_request` | MISSING | Ends a dead turn in seconds, not at 32k tokens | M | P1 | MIT; Hermes: GitHub shows no clear licence, idea only |
| 2 | Do not replay loop text: collapse repeated sentences in stored thinking before it goes back | HF 0731 #58, vllm#62935 | `RT/pai/convert.py:110` | MISSING, urgent with the passback edit | Stops one bad turn from spreading | S | P1 | idea |
| 3 | Leaked call markup is not an answer: match all DSML spellings, tell the model that nothing ran, two tries, then a clear error | OpenClaw `deepseek-dsml-grammar.ts`, oh-my-pi `stream-markup-healing.ts` | `RT/loop.py` (turn without calls), `RT/pai/events.py` | MISSING | Saves unattended runs; 0.02 % to 1.6 % of turns elsewhere, 0 in ours | S-M | P1 | MIT |
| 4 | Keep Relace out of agent chains; test hosts with one long nested call (8 fields of 1,500 characters) | vercel/ai#26298 | `api_server/model_info/profiles.py:73`, host test script | `relace/fp4` still listed | Fewer silent argument losses | S | P1 | idea |
| 5 | `length` without an answer: one retry with a larger cap or lower effort | hermes#110126, HF 1214 #41 | `RT/loop.py:1591`, `:1676`, `RT/backend.py:76` | MISSING | Long 1214 turns get an answer | S | P1 | idea |
| 6 | Add "combined input and output tokens" to the overflow texts | opencode#75673 | `RT/model_retry.py:185`, `api_server/chat/upstream_errors.py` | MISSING in both | Compacts in place of a dead run | S | P1 | idea |
| 7 | Repeat guard over a window: same call and same result 3 times in the last 12 calls; stop at 8 | opencode#59339 | `RT/loop.py:2206` | neighbours only, advice only | Finds rotations | S | P2 | idea |
| 8 | Clean tool results before storage: remove NUL, split `<｜` tokens with a zero-width space | opencode#58354, oh-my-pi `tool-markup-defuse.ts` | `RT/registry.py` `_filtered` | MISSING | No blocked session; less copied markup | S | P2 | MIT |
| 9 | Remove "Do one step at a time"; add a stop rule: "One check after the change is enough. Then answer." | HF V4.1 #39, senpi#7100 | `RT/prompt.py:47-50`, `:344` | OPEN | More parallel calls, fewer re-checks. The wording is ours, not tested | S | P2 | idea |
| 10 | Own tool for skill deletion | hermes#145063 | `RT/skill_manage.py:396` | one schema, archive on delete | No wrong delete | S | P2 | idea |
| 11 | One retry for a 400 without a clear reason, then the fallback model | pi#9482, opencode#58064 | `RT/model_retry.py:152`, `RT/model_fallback.py` | MISSING | Fewer dead runs from gateway faults | S | P2 | idea |
| 12 | Silence timer inside the stream (for example 90 s without a real event) | oh-my-pi#9741 | `RT/loop.py:1781` | only before the first event | Ends silent streams | S | P2 | idea |
| 13 | Send Unicode as it is in tool results (`ensure_ascii=False`) | [langchain#41609](https://github.com/langchain-ai/langchain/issues/41609) | `RT/pai/convert.py:67` | escapes: `ü` becomes `\u00fc` | German text +49 % characters in a sample with many umlauts, Russian 5.4 times (we ran it). One cache miss per thread | S | P2 | idea |
| 14 | A key per thread, another one per child | opencode#61556 | `RT/pai/model.py`, `openai_compat.py` | MISSING | Better cache on gateways | S | P2 | idea |

## 5. Open questions and gaps

- **1214 is nine days old.** Most counts are for V4.1 or 1017. We found no leak rate and no loop rate for 1214.
  Users say that it makes fewer tool errors (HN 50891608). It can also be that nobody counted yet.
- **Should all thinking go back?** DeepSeek asks for it. A production team saw fewer stalls in some cases without it
  (recipe#24). Our plan (send it, but clean it) is a GUESS. Test both on long runs.
- Not read: Reddit (HTTP 403), Linux.do (bot check), V2EX (did not load), Zhihu (empty page), X. A search result says
  that Linux.do users see loops at tool calls through resellers and not on the official API. We could not open the thread.
- Not verified: the cause of the Fireworks tokens in oh-my-pi#16255, and whether keep-alive comments really reset our
  30 s timeout.
- Roo Code, Aider, Crush and Stagehand gave almost nothing on V4.1 (0 to 3 hits each). `deepseek-harness` keeps user
  reports in Discussions; we did not search them (see reports 06 and 07).
- Issue texts often come from other AI agents. We marked counts as MEASURED only when the method was stated. We did not
  repeat any of them.
- Raw material: `_scratch/deepseek-research/05/` (local, about 170 issue texts in `i/`, pages in `web_*`).
