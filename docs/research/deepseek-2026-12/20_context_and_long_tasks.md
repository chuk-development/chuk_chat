# 20. Context and long tasks on DeepSeek V4.1 Flash

Date: 2026-12-23. Marks: MEASURED, DOCUMENTED, REPORTED, GUESS. "1214", "1017" and "0910" are the V4.1 Flash versions.
"V4 Flash" and "V4 Pro" are other models. A paper that tested them is not proof for 1214.
`RT/` is `agents/runtime/src/chuk_agents_runtime/`. Helper files: `_scratch/deepseek-research/20/` (local, not in git).

## 1. Result

1. **Money is not the reason to cut context.** One run of ours costs about half a cent (report 17). Tune for quality and time.
2. **Our ladder never fits this model.** It plans for 1M tokens. Our API refuses text over 1 MB, about 300k tokens. Then the summary call
   fails for the same reason, and we fall back to a trim. A trim is the worst method in the tests (49/60 right falls to 9/60).
3. **Scripts that call tools are the best proven gain for long lists of work.** 1214: 82.6 % to 89.4 %. Ours is hidden and cannot call MCP tools.
4. **A check that runs a command before "done" is the best proven gain for DeepSeek on long tasks.** Our judge only reads text.
5. **We cut each tool result to 5,120 characters before the model sees it once.** That is too early and too hard.
6. **Hidden tools do not save money here.** Each real change of our tool list lost the cached history: 26 of 26 times.
7. For web research, a harness change gave 1017 +11 to +13 points: page extraction for a goal, a fact list with URLs, batched fetches.
8. Folklore: a plan tool for strong models, recall of cut results, self-review by rewriting, more agents, deeper agents, longer prompts.
9. Harness tuning works for DeepSeek, but only with its own task set. We have 6 real tasks. We need 40 or more first.

## 2. The price of context

### 2.1 Prices

OpenRouter endpoint list for 1214, read 2026-12-23, USD per 1M tokens. DOCUMENTED.
<https://openrouter.ai/api/v1/models/deepseek/deepseek-v4.1-flash-1214/endpoints>

| Host | New input | Cached | Output | New / cached |
|---|---|---|---|---|
| deepseek, off-peak (peak is 2x) | 0.15 | 0.003 | 0.60 | 50 |
| relace | 0.10 | 0.002 | 0.40 | 50 |
| deepinfra/fp8 | 0.098 | 0.0029 | 0.294 | 34 |
| morph/fp8 | 0.047 | 0.002 | 0.181 | 24 |
| relace/prime | 0.02 | 0.014 | 0.10 | **1.4** |
| primalabs/mxfp4 | 0.02 | 0.018 | 0.10 | **1.1** |

"A cached token costs 1/50" is true only for some hosts. On the last two hosts all rules below turn around.
`relace/fp4` stands in our API profile (`api_server/model_info/profiles.py:73`). The list has no such host for 1214 today.

### 2.2 When a cut pays

You remove `D` tokens. `S` tokens stand after the first changed byte. The host reads these `S` tokens again at the full price.
Each later round saves `D` cached tokens. With `m` = price of new input and `h` = price of cached input:

```
cost of the cut   = S x (m - h) + cost of the summary
saving per round  = D x h
break-even rounds = S / D x (m/h - 1)  + summary / (D x h)
```

`m/h - 1` is 49 on deepseek and relace, 33 on deepinfra, 23 on morph, 0.4 on relace/prime. So a cut pays when it is near the end
of the history (small `S`), when it is big, and when many rounds follow. The same formula is in the torana article (section 3).

| Our rule | S (assumed) | D | Break-even, deepseek | morph | relace/prime |
|---|---|---|---|---|---|
| Drop tool traffic of old tasks, 16k (`old_task_tools_drop_tokens`) | 3k | 16k | 9 rounds | 4 | 0 |
| Fold 5 browser results, keep 3 (`browser_fold_step`) | 9k | 6k | 71 rounds | 32 | 1 |
| Tier 1 step (`tier1_step_tokens`) | 35k | 16k | 107 rounds | 49 | 1 |

Our runs on 1017 have 8 model calls at p50, 40 at p95 and 50 at most (report 17, MEASURED). So the second and third rule lose money
on the 1/50 hosts. The sums are small: one fold costs about $0.0013.

### 2.3 Whole runs, calculated

Model: 7,000 tokens base prompt, 400 output tokens and a 1,300 token result per round, off-peak deepseek price. No quality effect.
Program: `sim.py`. This is a calculation, not a measurement.

| Policy | Peak context at 300 rounds | 30 rounds | 100 rounds | 300 rounds | 600 rounds |
|---|---|---|---|---|---|
| Append only | 515k | $0.0173 | $0.0761 | $0.382 | $1.223 (over 1M) |
| Our browser fold | 178k | $0.0205 | $0.0767 | $0.282 | $0.714 |
| Compact at 100k, summary as a new request | 99k | $0.0173 | $0.0837 | $0.311 | $0.622 |
| Compact at 100k, summary as a continuation | 99k | $0.0173 | $0.0689 | $0.221 | $0.444 |
| Compact at 200k, continuation | 200k | $0.0173 | $0.0761 | $0.246 | $0.502 |
| Compact at 500k, new request (our plan at 1M) | 500k | $0.0173 | $0.0761 | $0.447 | $0.896 |

What this says:
- Up to about 70 rounds, append only is the cheapest or equal. All our runs are in this range.
- Above that, compaction pays even at 1/50. As a continuation it pays early; as a new request it needs 100 to 300 rounds. The browser fold is equal at 100 rounds and pays later.
  "Never touch the history" is wrong for very long runs.
- A **continuation** reads the old history from the cache. At 200k tokens it costs $0.0006 to read, a new request $0.03.
- Re-reading 80k cached tokens costs as much as writing 400 output tokens. Below that size, output is the cost, not context.

### 2.4 Other people measured the same

- torana, V4 Pro, 75 sessions, 2026-07-21: compaction of tool output saved about 2 %, inside the noise. Their gate made zero summary
  calls, because no cut could pay. MEASURED. <https://dev.to/projectescape/does-compacting-tool-output-lower-a-coding-agents-api-bill-ena>
- ContextPipe, V4 Pro, 3 tasks x 3: compaction sent 30 % fewer tokens and 17 % fewer calls, but the flat history was about 11 % cheaper.
  The limit is a cached price of 14.5 % of the new price. MEASURED, tiny sample. <https://arxiv.org/html/2609.00749v1>
- TokenPilot, GPT-5.4-mini: a stable prefix cut the cost from $8.31 to $4.35. Trimming results before they enter gave $2.87.
  Without a tool to get the full text back the score fell from 80.9 to 77.1. MEASURED. <https://arxiv.org/pdf/2606.17016>
- rtrvr.ai, V4 API, browser agent: cache hits 24 % to 87 % from prompt order alone. JSON mode used another cache, so the same text missed.
  MEASURED, vendor blog. <https://rtrvr.ai/blog/deepseek-prefix-caching-browser-agents>

So: **cut a result when it enters, never later; if you must cut later, cut once, big, near the end.**

### 2.5 Cache life

- DeepSeek's own API: a hit needs a full match of a stored unit. Units end at the end of a request, at the end of an answer and at fixed
  steps. Unused units go after "a few hours to a few days". DOCUMENTED. <https://api-docs.deepseek.com/guides/kv_cache/>
- Our hosts: after a pause of 2 hours or more only 1 % came from the cache (report 17, 73 runs, MEASURED).
- Our 30 minute idle rule is therefore right for our hosts and wrong for DeepSeek's own API.

## 3. Quality and context length

- **V4 Pro**, MRCR with 8 needles: above 0.82 up to 256k tokens, 0.59 at 1M. "Highly stable" to 128k, a visible fall after it. MEASURED by DeepSeek.
  V4 Flash has 76.9 to 78.7 at 1M, V4 Pro 83.3 to 83.5. <https://arxiv.org/html/2606.19348v1>, <https://huggingface.co/blog/deepseekv4>
- **V4.1 Flash**, coding session, 3 seeds, low effort, run on 2026-10-22: 12, 9, 11, 10 and 11 of 12 questions right at 19k, 74k, 286k, 571k and
  913k tokens. Over all models, single facts and early rules were right at each length. Only counting over the session failed,
  already at 74k. MEASURED, small. <https://openrouter.ai/blog/tutorials/context-rot/>
- **0910**: training with 1M instead of 512k context "continues to improve" Terminal-Bench 3.0. MEASURED by DeepSeek. <https://arxiv.org/pdf/2609.19969>
- I found **no curve for 1214**.

Working rule (GUESS from this): up to about 130k tokens the length is no problem. To 250k it is acceptable. Do not ask the model to
count or to list from memory. Keep counts and lists in a file or in state.

**What compaction costs in quality:**
- Same source: keep only the newest turns: 49/60 to 9/60. Summary in blocks of 16,000 characters with exact ids: 54/60. V4.1 Flash went from 10 to 12 of 12.
- CompAct-Bench: tasks that were solved 3 of 3 times fell to 56.7 % on average after one compaction to 10 %. V4 Pro as the writer: 57.8 %.
  MEASURED. <https://arxiv.org/pdf/2611.25673>
- "Benchmarks are compaction-friendly": a trigger between 160k and 380k made no clear difference for models with 1M context. No method beat
  a plain summary by the same model. A smaller summary model cost some models up to 20 points. The first summary lost about one of three rules.
  Rules about how to work are lost 6 times more often than what to build. MEASURED, not on DeepSeek. <https://arxiv.org/pdf/2610.31778>
- 27 % of the tool output is used later (GPT, Claude, Qwen). MEASURED. <https://arxiv.org/html/2611.12122>

## 4. Tool loading

### 4.1 Hide tools or show them

- Report 18, 1214: 5, 20 and 60 tools gave 0 wrong tools in 45 calls. MEASURED. So there is no accuracy reason to hide tools up to 60.
- Tool-Prune, Claude Sonnet 5.5, 1,610 sessions: 60 tools hidden 96.2 %, shown 94.9 % (noise). 443 tools hidden 88 % at $0.042,
  shown 86 % at $0.037 and one request less. Choosing new tools for each prompt cost 2.5 times more. MEASURED. <https://arxiv.org/html/2612.12523>
- Small models (1.7B, 2B) do not search on their own. A search by the harness was equal to the full list. MEASURED.
  <https://www.comet.com/site/blog/small-models-big-tool-catalogs/>
- I found no test of hidden against shown tools on DeepSeek above 60 tools.

**Where a new tool stands in the prompt.** The chat template of 1214 writes the tools directly after the system text, before the
history. DOCUMENTED: `chat_template.jinja` lines 119-126 and 198-201,
<https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1214>. So a changed list keeps the system text and loses the history.

**Our traces, 1017, 90 runs, 1,158 calls** (`toolmiss.py`, compares the real tool list of neighbour calls). MEASURED:

| Tool list between two calls | Cache kept | Cache lost |
|---|---|---|
| Same | 944 | 97 |
| Changed | **0** | **26** |

After a change about 6,400 tokens stayed cached. At least 14 of the 26 changes added ten tools at once, because a search returns up to ten.
The 26 changes cost 319k tokens again, about $0.05 at list price in five weeks. So the harm is time and rounds, not money.
Report 17 says that the tool number never changed. Its counter is `payload_prepared.tools` (`RT/loop.py`), and that counter leaves out found
tools. The field `gen_ai.tool.definitions` shows the change. Please correct that line there.

**Break-even for hiding** (deepseek price). One late tool with 50k tokens of history costs $0.0074. That equals 245 rounds that carry
10,000 tokens of schemas, or 816 rounds that carry 3,000. A cold start with 10,000 tokens of schemas costs $0.0015 once.

Rule: show everything while the list has at most about 60 tools and 15,000 tokens. Hide the rest, but do not change `tools[]` later.
Three ways to do that, best first:
1. Scripts: one fixed tool, all others are functions in it (4.2). OpenCode 2 does this for MCP servers by default. DOCUMENTED: <https://opencode.ai/v2/docs/mcp-servers/>
2. A fixed tool `call_tool(name, arguments)`. The search result contains the schema, so it stands at the end of the prompt. GUESS: not tested on 1214.
3. Native late loading. DeepSeek has it for `deepseek-flash`, in the Responses and Anthropic formats only, not in Chat Completions.
   DOCUMENTED: <https://api-docs.deepseek.com/guides/anthropic_api/>, <https://api-docs.deepseek.com/api/create-response/>

### 4.2 The model writes code that calls tools

| Test | Model | Tool calls | Code | Notes |
|---|---|---|---|---|
| Four Pydantic AI benchmarks | **1214** | 82.6 % | **89.4 %** | one run per task |
| Billing, 10 tasks | 1214 | 90 %, $0.17, 1,033 calls | 100 %, $0.040, 125 calls | |
| SQL, 10 tasks | 1214 | 80 %, 496 requests | 80 %, 264 requests | |
| Research and deck, 1 task | 1214 | 77.8 % | 88.1 % | 7 scripts failed first |
| Same four benchmarks | 0910 | 55.4 % | 57 % | billing fell from 70 to 40 % |
| Long jobs, 60 to 500 records | V4.1 Flash | 81 % | 100 % | cost -73 %, time -56 % |
| 200 items | V4.1 Flash | 64 requests, 2.8M tokens | 11 requests, 86k tokens | |
| 50 everyday tasks | V4.1 Flash | 96 % | 95 % | cost -34 % |
| DeepSWE v1.1 / Terminal-Bench 2.1 | 0910 | 70.5 / 85.8 (26 tools) | 67.6 / 85.8 | one bash tool: 72.6 / 90.6 |

MEASURED. Sources: <https://pydantic.dev/models/list/deepseek-v4.1-flash-1214/> (2026-12-20), <https://pydantic.dev/models/list/deepseek-v4.1-flash/>,
<https://pydantic.dev/articles/why-code-mode-is-the-future> (2026-10-28, 5,276 runs, all models), table 4 of <https://arxiv.org/pdf/2609.19969>.
The Pydantic numbers come from a vendor of code mode.

- **It helps** with many equal steps, sums, filters and big results. The gain starts between 20 and 50 items.
- **It hurts** with small jobs (5 items: +21 to +38 % cost on three of five tasks) and does not help with coding. For coding, one shell is best.
- **Risk:** a script that stops in the middle and runs again can write twice.
- For us it fits exactly: `search_email` results are 57 % of all carried result tokens (report 17). That is an MCP tool. Our script tool refuses MCP tools.

## 5. Long tasks: gain or folklore

| Technique | Evidence | Verdict |
|---|---|---|
| **Run a check before "done"** | RiseHarness on V4 Flash kept four changes. All four are checks at the end: 56.8 to 64.0 % on the tuning set; all four tries right 37 to 51 %. On a set it did not tune on: +3.1 points. MEASURED <https://arxiv.org/pdf/2610.27435> | **Real gain** |
| Self-review by the same model | V4 Flash, small tasks: found 0 errors, cost +64 %, 10 % false alarms. In 12-step runs with one wrong tool result, 45 of 45 wrong runs said "success". MEASURED <https://github.com/vitamin33/agent-eval-labs>. 1214 audits its own code worse than 1017: 52.5 against 57.2 %. MEASURED <https://bito.ai/blog/deepseek-v4-1-flash-1214-vs-1017/> | Weak |
| Judge with a yes/no list | 1214 agrees with a judge panel in 90 %, rank 2 of 57. 0910: 70 %. MEASURED (Pydantic page) | Good as a judge of others |
| Claims of "done" | 92 % of all claims came from runs that never passed (15 models, two of them V4). MEASURED <https://arxiv.org/pdf/2610.14146> | Never trust the claim |
| Plan or todo tool | Nemotron-3 and Mistral: +11.6 points for a 30B model. For strong models cost -30 %, score -0.4 to -2.0. MEASURED <https://arxiv.org/pdf/2609.20804> | Saves rounds, no score gain. No DeepSeek test |
| Get cut results back with a tool | Same source: 0.007 calls per task at 128k, no score gain. TokenPilot says it helps (2.4) | Mixed |
| Written procedures (skills) | V4 Flash 27.5 to 44.7 %, V4 Pro 26.9 to 50.1 %, with good hand-made skills. MEASURED <https://arxiv.org/html/2602.12670v4> | **Real gain** |
| Learned rules in memory | +5.6 points for memory alone, tools +3.3, checks in code +2.2, **system prompt alone -2.3** (GPT-5.4, 89 tasks). The full set moved V4 Flash from 51.7 to 61.8 %. MEASURED <https://arxiv.org/pdf/2604.25850> | Rules in code beat rules in the prompt |
| Sub-agents, coding | V4 Pro, Terminal-Bench 2.1: one agent 76.7 %, teams 67.5 to 75.5 %. MEASURED <https://arxiv.org/pdf/2609.19759> | Hurts |
| Sub-agents, wide tasks | Same source, everyday tasks: one agent 53.6, teams 52.7 to 71.8 (note below). Best size: 4 agents, depth 1 | Helps when parts are independent |
| Agent team trained for it | 0910: ProgramBench 20.4 to 30.0 % at 8 hours. No token cost given. MEASURED (V4.1 paper, 5.3.5) | Only for very long work |
| Best of n | V4 Flash: one try 72.2 %, any of four 86.5 % (RiseHarness table 1). A selector that uses V4 Flash token scores gets 88.0 % from five tries of a stronger setup. MEASURED <https://arxiv.org/pdf/2611.34132v1> | Real, costs n times. Only where a check exists |
| Ask a stronger model | Gemini 3 Flash with 3.1 Pro as advisor: 44 to 81 % of the gap closed at less than half the price. Asked by a rule, not by the model. MEASURED <https://arxiv.org/html/2610.13870v1> | Real. No DeepSeek test |
| Restate the goal | I found no clean test | Unknown |

Note on wide tasks: the everyday benchmark (AgentIF-OneDay) gave 53.6 for one agent, and 59.9, 65.9, 52.7 and 71.8 for four team designs.
So three of four designs helped and one did not. Deep research: 51.5 for one agent, 48.4 to 55.2 for teams.

The four RiseHarness checks, each fires at most once per run (appendix B.2):
1. The model gives a command and its expected exit code with "done". The harness runs it.
2. The task names a command, but the model ran another one. The harness asks for the named one.
3. The harness runs the check in the environment, with a limit of 30 s. An exception of the harness does not block.
4. A value that supports "done" was read in one way only. The harness asks for a second way.

**Web research on 1017.** SearchEvo changed only the harness, with 25 practice tasks and 4 accepted edits. MEASURED, 2026-12.
<https://arxiv.org/pdf/2612.15230>
- DRACO, tasks not used for tuning: 66.2 to 77.2. ResearchRubrics, not seen: 62.2 to 74.8. BrowseComp100: 92, DeepSeek Harness 87.
- WideSearch: cost -57 %, score +7.7. Double fetches -84 to -88 %. One call now does 2.7 to 3.5 web actions instead of 1.0.
- What worked: a page extractor that gets the goal; a list of exact facts with URLs that the model reads again before it writes.
- What failed: a minimum length, stricter budgets, shorter prompts. Bigger context "almost unchanged". An extra self-check pass helps
  small models and hurts large ones.

## 6. Automatic harness tuning

- **Gain depends on the start.** HarnessOpt-Bench: +0.31 from an empty harness, +0.02 from a mature one. In 115 of 162 runs the validation score
  was higher than the test score. Gains move to another model only in part. MEASURED. <https://arxiv.org/html/2608.06301>
- **V4 Flash can show zero gain.** Task-CoEvolve: 10 rounds, best candidate 70.8 %, start 70.8 %. MEASURED. <https://arxiv.org/pdf/2608.20169>
- **A harness tuned for GPT does not fit.** StateM on V4 Flash: 82.7 % start, 82.0 % with the GPT rules, 88.1 % after its own tuning. Tuning cost $37,
  the final test $15 (445 runs). It tuned on the same tasks that it reports. MEASURED. <https://arxiv.org/pdf/2608.15089>

**What we can run.** `agents/bench` measures speed. Its folder `topic_memory` measures quality, but only of the memory: 178 tuning cases and
84 held-out cases, checked by code. `scripts/sidekick_eval.py` runs the real executor, but has 6 tasks that a person must judge.

| Step | What | Cost on 1214 (GUESS) |
|---|---|---|
| A, now | GEPA on the memory prompts, `topic_memory` as the score | inside the existing 8 EUR limit, about 6 h per full round |
| B, first | 40 to 60 tasks with code checks for `sidekick_eval`: mail, files, web, long lists. Half stays sealed | our time, 2 to 4 days |
| C, then | SearchEvo loop: one layer per edit, tools first, prompt last; 25 tasks x 4 runs x 8 candidates = 800 runs | $4 to $25 at $0.005 to $0.03 per run |
| D, end | 25 sealed tasks x 8 runs, old and new = 400 runs | $2 to $12 |

At 100 runs and a pass rate of 70 % the standard error is 4.6 points. A gain under about 9 points is not visible. Do not accept smaller ones as proof.
GEPA (<https://github.com/gepa-ai/gepa>), Meta-Harness (<https://github.com/stanford-iris-lab/meta-harness>) and VeRO
(<https://github.com/scaleapi/vero>) are MIT. I found no code link in the SearchEvo paper. The loop is easy to write ourselves.

## 7. Speed

- 1214 against 1017 on long coding sessions: 8.9 against 18.9 minutes, 57 % fewer context tokens. It sends several calls at once. MEASURED (bito).
- Parallel reads: we have them, 10 at once (`RT/pai/tools.py:69`). Right. Our prompt still says "Do one step at a time" (`RT/prompt.py:48`),
  one line before "Call independent tools in the same round". Report 18 saw no harm (15/15), but the line is wrong for 1214. Delete it.
- Start tools early while the model still writes: AOSpec -9 to -22 % total time on Terminal-Bench. MEASURED <https://arxiv.org/pdf/2608.00881>.
  SWAN hides 30 to 86 % of tool time with Qwen3-8B. MEASURED <https://arxiv.org/pdf/2612.00940>. For scripts 1.0 to 1.2 times faster. MEASURED
  <https://alexzhang13.github.io/blog/2026/spec-ptc/>
- For us it is not worth it now. 86 % of our tool time is shell and Python (report 17). These calls have side effects, so we may not guess them.
  Read tools are about 5 % of the wall time. The wait for the first token is 35 %. Host choice and fewer rounds win more.

## 8. Our rules against DeepSeek's prices

| Rule | File | Verdict |
|---|---|---|
| Stable system prompt, clock and recall after the prompt, append only | `context.py`, `docs/PROMPT_CACHE_SECTIONS.md` | **Right** |
| Update as a note, rebuild the system prompt only after compaction | `PROMPT_CACHE_SECTIONS.md` | **Right** |
| Summary as a continuation | app: yes. Agents: **no**, `AuxSummarizer` sends a new request (`context.py:435`) | App right, **Agents wrong** |
| Summary by 1017, no thinking, 512 output tokens | `backend.py:988` | **Wrong.** Ten fields do not fit. A weaker writer costs quality |
| Tier 1 at 30 %, tier 2 at 50 % of the window | `context.py` `for_model` | **Wrong at 1M.** Text over 1 MB gets 413 (`openai_compat.py:797-802`) at about 300k tokens. Tier 2 starts near 500k |
| Keep 10,000 tokens of the newest turns | `tail_token_cap` | **Too small** at this window. Use 30k to 40k: $0.005 once |
| Truncate old results in steps | `tier1_frontier` | Steps are right. It needs about 107 rounds to pay on the 1/50 hosts |
| Fold browser results: keep 3, step 5, 150 tokens | `_fold_browser_results` | **Wrong at 1/50**: +18 % at 30 rounds. Right on relace/prime. Start it only above about 100k tokens |
| Drop tool traffic of old tasks at 16k | `old_task_cut` | Good design: the cut is near the end. 16k is low for 1M. Use 60k |
| Drop tool traffic after 30 minutes | `idle_cut` | Right for our hosts, wrong for DeepSeek's own API |
| Cut a result when it enters | `tool_spill.py` | **Right idea, wrong size.** 4,096 + 1,024 characters |
| Hide all tools from the first token | `tool_search.py`, `DEFAULT_THRESHOLD = 0` | **Wrong reason.** The text says "paid on every round". At 1/50, 10,000 tokens cost $0.00003 per round |
| A found tool stays | `pai/tools.py` | **Right** |
| `read_tool_result`, `edit_file`, `apply_patch`, `run_tool_script`, `ask_user` hidden | `deferrable=True` | **Wrong.** The spill notice names a tool that is not in the list. The first use loses the cached history |
| MCP loader above 30 tools or 20,000 characters (app) | `mcp_on_demand.dart` | Limit is low for DeepSeek. About 60 tools is enough |
| Script tool: no MCP tools, 20,000 characters of output | `codemode.py` | Safe design, **wrong list**. The biggest results come from MCP |
| Sub-agents: 4 at once, 6,000 characters back | `subagents.py` | **Right** |
| Sub-agents: depth 2 | `DEFAULT_MAX_DEPTH` | Not supported by data. Depth 1 was best on V4 Pro |
| Goal judge: reads 12,000 characters, "not sure" means done | `goal_judge.py` | Cheap and safe, but it reads claims. It cannot see a wrong state |
| Goal text in each round, 3 equal blockers | `goal.py` | Fine. No test found for or against |
| Answer check: second model call, at most 2 refusals | `answer_check.py` | Keep it: our own runs show a gain (`docs/agents/SIDEKICK_EVAL.md`, one task). It does not rewrite, so SearchEvo's warning does not fit fully |
| Todo tool hidden | `todo.py` | **Right.** Low value |

Two details:
- Spill check, run locally: 20,000 characters from `read_file`, `web_fetch` and `run_command` became about 5,360. `web_fetch` promises 40,000 in its
  description. 20,000 characters cost $0.0009 once and $0.00002 per later round. A second read costs a full round, 4.6 s at p50. MEASURED.
- A redaction pass runs before our summary call. A continuation to the same model and host sends nothing new, so only its output needs it.

## 9. What to copy

| # | Idea | Source | Our file | Status today (checked) | Expected effect on DeepSeek | Effort | Prio | Licence |
|---|---|---|---|---|---|---|---|---|
| 1 | Cap the working window at about 250k tokens. Compact at 160k to 200k, keep 30k to 40k | 2.3, 3 | `RT/context.py` `for_model` | MISSING: uses 1M | No 413, no blind trim | S | P1 | own |
| 2 | Summary as a continuation on the run's model, 4k to 8k output. In blocks when the text is too big. Copy the user's rules word for word next to it | section 3; aisa-group/compaction | `RT/context.py:435`, `RT/backend.py:988` | MISSING in Agents | Summary works again; read cost 1/50 | M | P1 | MIT, own code exists in the app |
| 3 | `run_tool_script` always visible; allow read-only MCP tools through the same approval check | pydantic-ai-harness, OpenCode 2 | `RT/codemode.py:61,775` | PARTLY: hidden, no MCP | Long lists: 81 to 100 %, cost -73 % (V4.1 Flash) | M | P1 | MIT (Pydantic) |
| 4 | `update_goal complete` takes a check command and exit code. The host runs it, 30 s, refuses once, fails open. Same for coding runs | RiseHarness B.2 | `RT/goal.py:593`, `RT/goal_judge.py` | MISSING | +3 to +7 points, more stable (V4 Flash) | M | P1 | idea |
| 5 | Larger first view: 24,000 characters for `read_file` and `web_fetch`, 10,000 for shell. Show `read_tool_result` always | <https://arxiv.org/pdf/2609.20804> uses 24k; DeepSeek's setup for Codex 10,000 tokens (report 09) | `RT/tool_spill.py:42,45` | 5,120 for all | Fewer second reads | S | P1 | own |
| 6 | Show `edit_file`, `apply_patch`, `ask_user`; hide only above 60 tools or 15k tokens; search returns 3 to 5, not 10 | 4.1 | `RT/tool_search.py:97`, `registry.py` | Hides all | One round less per task, history stays cached | S | P1 | own |
| 7 | `web_fetch` with several URLs and a `goal`: a cheap call takes the facts with exact quotes; full text goes to the spill file | SearchEvo L4 | `RT/web_fetch.py` | MISSING: one `url`, `grep` only | +11 to +13 points together with 8 (1017) | M | P1 | idea |
| 8 | Fact list with URLs in a file; the model reads it before the answer; refuse a second fetch of the same URL | SearchEvo L3 | new, `RT/skills` | MISSING | see 7 | M | P2 | idea |
| 9 | Fold and tier 1 only above about 100k tokens, and use the host's price ratio | 2.2 | `RT/context.py` | Fixed numbers | Up to 15 % less in browser runs | S | P2 | own |
| 10 | 40 to 60 tasks with code checks, then the tuning loop | 6 | `scripts/sidekick_eval_tasks.json` | 6 tasks | Makes all other changes provable | L | P1 | own; GEPA MIT |
| 11 | Ask a stronger model at two points only: no progress, and before a costly "done" | ARIA | `RT/model_routes.py`, `RT/loop.py` | MISSING | Unknown on DeepSeek | M | P2 | idea |
| 12 | Depth 1 for sub-agents | 2609.19759 | `RT/subagents.py` | 2 | Fewer tokens | S | P3 | own |
| 13 | Best of 2 or 3 when a test exists | 5 | none | MISSING | Up to +14 points (any of four, V4 Flash) | M | P3 | idea |
| 14 | Add found tools to the trace counter | 4.1 | `RT/loop.py`, `payload_prepared` | Counter leaves them out | Correct statistics | S | P2 | own |

## 10. Open questions and limits

- No source measured context length, compaction, hidden tools above 60, or an advisor on **1214**. The best 1214 data is one run per task.
- The break-even tables use assumed sizes for `S`, `D` and the tokens per round. The formula is exact, the inputs are not.
- I read the 413 chain in the code. I did not trigger it. The 16 failed summary calls in report 17 are real.
- 12 of the 26 tool list changes have cut definitions in the trace. I saw that they differ, not how.
- 97 cache losses had no change of the tool list. In report 17 our ladder explains 27 losses. The rest is probably routing.
- "Text over 1 MB is about 300k tokens" uses 3.5 characters per token, from OpenRouter's coding session with V4.1 Flash. Mail or German text can differ.
- Most papers are preprints from 2026. I read the main tables, not all appendices. I did not repeat any test.
- An option for later: Pydantic's Monty (MIT) as the sandbox for scripts. I did not compare it with ours.
