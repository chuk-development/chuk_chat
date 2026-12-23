# 17. What goes wrong in our real agent runs on DeepSeek

Data: one consistent copy of the host state database (2026-12-23 17:22), the four trace files next to it
(2026-11-16 to 2026-12-23) and six agent journals. Counts only, no content.
Marks: MEASURED (we counted it here), GUESS (our inference). All numbers are MEASURED unless marked.
"1017" and "1214" are DeepSeek V4.1 Flash 1017 and 1214. "GLM" is GLM 5.3 Flash. Weeks are ISO weeks.

## 1. Result

1. **No run in the data used 1214.** All 129 V4.1 Flash runs used 1017, also the run of 2026-12-23 16:59, after a host
   restart. The host default is still 1017 (`backend.py:72`, `:642`, `memory_gateway.py:77`), and all 5 stored agent models are 1017.
2. 114 of 129 runs ended "finished" (1 of them was stopped). 15 failed before the first answer, 12 of them in one outage of 4 days.
3. 12.6 of 100 tool calls failed (234 of 1 859). Two groups make 69 %: invalid arguments (84) and HTTP errors of web tools (77).
4. One tool made half of the invalid arguments: `dashboard` failed 44 of 45 times. The model sent an empty `widget` each time.
   The schema declares `widget` as an object without properties. It is unchanged today.
5. In 128 of 1 392 model turns (9 %) every tool call failed. These turns cost about 3.4 M prompt tokens and 10 minutes.
6. The big context summary fails since 2026-12-08: 16 calls got `request_too_large`. Earlier ones were cut at 512 output tokens.
7. Mail search results carry the same data twice (`content` and `structured`), in 269 of 331 checked results.
8. 86 % of the prompt tokens came from the cache. The other 14 % made about 72 % of the money.
9. Answers are clean: no leaked tool markup, no empty answer except one stopped run, no scheduled run without a tool call.
10. We have no browser run on DeepSeek at all. Nothing in this report proves browser quality.

## 2. Runs, models, weeks

| Model | Runs | Finished | Failed | Stopped by user | Model calls | Tool calls | Prompt tokens | Cached | Output |
|---|---|---|---|---|---|---|---|---|---|
| 1017 | 129 | 113 | 15 | 1 | 1 301 | 1 859 | 47.9 M | 86 % | 628 k |
| 1214 | 0 | - | - | - | - | - | - | - | - |
| V4 Flash 0731 | 8 | 6 | 2 | 0 | 16 | 12 | 0.27 M | 68 % | 2 k |
| GLM | 512 | 498 | 11 | 3 | 1 366 (a) | 1 222 | 14.7 M (a) | 58 % | 43 k |
| no model stored | 10 | 4 | 6 | 0 | 0 | 50 | - | - | - |

(a) 61 early GLM runs have no counters, so the true GLM numbers are higher.
"Finished" means that the loop ended normally. It does not mean that the answer was right. We have no rating of answers.
The error rates below use 1 859 calls of 1017 and 1 222 calls of GLM.

| Week | 1017 runs | Failed | Model calls | Tool calls | Tool errors per 100 | Prompt | Cached | EUR |
|---|---|---|---|---|---|---|---|---|
| W46 | 26 | 3 | 127 | 152 | 32.9 | 4.1 M | 79 % | 0.292 |
| W47 | 16 | 0 | 246 | 367 | 14.2 | 10.6 M | 82 % | 0.630 |
| W48 | 11 | 0 | 173 | 259 | 13.9 | 7.2 M | 84 % | 0.118 |
| W49 | 19 | 0 | 269 | 342 | 13.2 | 9.6 M | 88 % | 0.070 |
| W50 | 24 | 0 | 303 | 447 | 6.5 | 10.2 M | 90 % | 0.072 |
| W51 | 23 | 9 | 122 | 194 | 9.3 | 4.0 M | 88 % | 0.065 |
| W52 (3 days) | 10 | 3 | 61 | 98 | 4.1 | 2.2 M | 90 % | 0.028 |

The trend is good: fewer errors, more cache, a lower price. Changes in the runtime and in the task mix both play a part. We cannot
separate them.

**Failed runs on 1017.** 3 runs on 2026-11-12: provider refused, API error, and 31 minutes of HTTP 502. 12 runs from 2026-12-18 to
2026-12-21: every scheduled run of four days died with `ModelHTTPError`, most of them after 0.1 to 0.3 s. The stored reason has only the class name
(`_human_failure`, `agents/executor/src/chuk_agents_executor/executor.py:857`), the trace has no status code, and the service log of
those days is gone. So we cannot name the cause. The missing HTTP status is itself a defect.

**Size of a 1017 run** (113 runs with model calls): 8 model calls at p50, 40 at p95, 50 at most. Wall time 58 s / 470 s / 1 743 s.
The 20 biggest runs hold 65 % of all prompt tokens.

| Steps in the run | Runs | Share of prompt tokens | Prompt per call | Tool calls per turn | Errors per 100 calls |
|---|---|---|---|---|---|
| 1 to 3 | 29 | 2 % | 17.9 k | 0.5 | 5.3 |
| 4 to 9 | 36 | 10 % | 21.0 k | 1.2 | 26.0 |
| 10 to 19 | 29 | 26 % | 31.5 k | 1.4 | 10.5 |
| 20 to 39 | 13 | 36 % | 47.8 k | 1.5 | 3.9 |
| 40 and more | 6 | 25 % | 47.4 k | 1.3 | 18.6 |

There is no clear sign that long runs make more errors. The high values in rows 2 and 5 contain the `dashboard` runs. Groups of 6 and 13 runs are small.

## 3. Tool-call failures

| Class | 1017 (n = 1 859) | per 100 | GLM (n = 1 222) | per 100 |
|---|---|---|---|---|
| invalid arguments | 84 | 4.5 | 5 | 0.4 |
| web HTTP error | 77 | 4.1 | 1 | 0.1 |
| shell: path missing | 25 | 1.3 | 4 | 0.3 |
| sign-in needed | 13 | 0.7 | 0 | 0 |
| shell: other non-zero exit | 16 | 0.9 | 9 | 0.7 |
| not found | 7 | 0.4 | 1 | 0.1 |
| timeout | 5 | 0.3 | 0 | 0 |
| other tool error | 5 | 0.3 | 5 | 0.4 |
| unknown tool | **0** | 0 | 5 | 0.4 |
| browser in use | 0 | 0 | 4 | 0.3 |
| no stored result | 2 | 0.1 | 2 | 0.2 |
| refused by policy or user | 0 | 0 | 0 | 0 |
| **all** | **234** | **12.6** | **36** | **2.9** |

Do not read this table as "GLM is better". 780 of the 1 222 GLM calls are `mail_list` and `automation_result`, two trivial calls. The
1017 runs do research, shell and mail work. No 1017 call had broken JSON in its arguments.

| Tool and class (1017) | Failed / calls | Runs | Days | Last seen | State today |
|---|---|---|---|---|---|
| `dashboard`, empty object | 44 / 45 | 3 | 2 | 11-16 | schema unchanged, **open** |
| `web_fetch`, 404 / 403 / 401 | 44 / 231 | 20 | 16 | 12-22 | **open** |
| `web_search`, 502 of our API | 33 / 325 | 10 | 10 | 11-30 | not seen again |
| `run_command`, path missing | 23 / 303 | 20 | 18 | 12-23 | **open** |
| `run_command`, escalation arguments | 20 / 303 | 14 | 12 | 12-11 | fixed (`escalation.py:99-109`, `ede27593a`, `e4cd163a3`) |
| `search_email`, query syntax | 17 / 435 | 10 | 10 | 12-10 | open, connector little used since |
| `python`, time limit | 5 / 50 | 5 | 1 | 12-05 | one media task |

### 3.1 The empty `dashboard` object

All 44 failed calls have `widget: {}`. All came through one provider (fireworks/serverless). In 35 of 44 turns the model's own
reasoning has words such as "empty" or "not passed" (keyword match). So the model knew the problem and could not repair it. One run made 39 `dashboard`
calls, 1 of them good. The longest chain of identical calls was 17. The repeat guard (notes at 3, 5 and 8 calls) did not stop it.
Our registry is not the filter: an offline test passed a full object through `ToolRegistry.dispatch` without loss, and the stored
assistant rows already hold `{}`.
GUESS: the provider decodes arguments under a grammar made from the schema. An object without `properties` then allows only `{}`.
A replay of one synthetic call against each provider can prove it. We did not call a model.
The same shape is in `chat_document` (`rows[]`, `chart`), `dashboard.patch` and `fetch_file.ref` (declared schemas in the trace). `chat_document` failed 2 of 4 calls.

### 3.2 Guessed URLs

| URL of a `web_fetch` call (1017) | Calls | Failed | 404 |
|---|---|---|---|
| was in the prompt or in an earlier result | 145 | 19 (13 %) | 5 |
| new, so built or remembered by the model | 84 (37 %) | 23 (27 %) | 22 |

A new URL gives a 404 in 26 % of the calls. A known URL does so in 3 %. (2 of 231 calls had no usable URL match.)

### 3.3 Same wrong directory, day after day

`run_command` failed 23 times because a path was missing. 20 of these start with `cd` to one of only 4 different directories, and one of them
accounts for 11. A scheduled task repeats the same mistake in each new run, because nothing keeps the correction. The model always repairs it, at the price of one turn.

### 3.4 What 1017 does after an error

| Class | n | Same call again | Same tool, new arguments, works | Same tool, new arguments, fails | Other tool | Answers at once |
|---|---|---|---|---|---|---|
| invalid arguments | 84 | 33 (all `dashboard`) | 28 | 12 | 9 | 2 |
| web HTTP error | 77 | 0 | 21 | 19 | 28 | 9 |
| shell path missing | 25 | 0 | 21 | 4 | 0 | 0 |
| sign-in needed | 13 | 0 | 0 | 0 | 9 | 4 |
| shell, other + timeout | 21 | 0 | 16 | 1 | 4 | 0 |

- 1017 repairs well when the error text says what to change. In 25 of 25 path errors the shell worked later in the same run.
- It repeats an identical call almost only when it cannot see why the call failed. 48 repeated identical calls in 8 runs: 38 are `dashboard`, 7 `search_email`.
- 68 of 116 runs with stored turns had at least one failed call.
- It does not give up early: 17 of 234 failures were followed directly by the answer.

## 4. How runs end (113 runs of 1017 with model calls)

| Check | 1017 | Note |
|---|---|---|
| Scheduled run without any tool call | **0 of 72** | on 2026-10-27 it was 10 of the last 12 runs |
| Chat run without a tool call | 14 of 36 with a human prompt | all prompts are 2 to 59 characters, 11 on one day; probably greetings and tests |
| Empty answer | 1 | the run that the user stopped |
| Announce-only ending ("I will now ...") | 0 | 3 pattern hits; all three were real short results |
| DSML, `<tool_call>`, `<think>`, special tokens in the answer | 0 | also 0 in the text next to tool calls |
| Tool-like tags inside the reasoning | 1 of 1 281 turns | not visible to the user |
| Chinese, Japanese or Korean characters | 0 | answers and reasoning |
| Wrong language | not shown | 0 of 37 German prompts got an English answer. 4 very short prompts got an English answer; the test cannot tell the language of such a prompt |

40 scheduled prompts are written in English and got a German answer. The user reads German, so we do not count this as an error.
GLM: 21 of 451 runs without a tool call, also no leaked markup.

## 5. Browser tasks

DeepSeek 1017: **0 browser calls**. The only browser calls are 32, in 8 runs, in W36 and W37, on GLM or with no stored model. 8 of the 32
failed (25 %): browser profile in use, connection closed, or a tool name that the registry did not know. 7 of 8 runs gave an answer. These runs
have no token or step counters. Three small runs (1, 2 and 3 calls) failed on every browser call; one run had 18 good calls in 284 s.
This sample is too small and too old for a rate. Browser quality on 1214 must come from a benchmark, not from this database.

## 6. Tokens and money

Trace: 1 158 good calls of 1017.

| Per call | p50 | p95 |
|---|---|---|
| Prompt tokens | 32.4 k | 78.9 k |
| Output tokens | 359 | 1 421 |
| Reasoning tokens | 178 | 1 058 |

Reasoning is **60 %** of the output tokens (354 k of 588 k). 89 calls (8 %) had no reasoning.

**Prices differ more than anything else.** The cost lines fit these prices exactly (EUR per 1 M tokens):

| Provider (1017) | Fresh prompt | Cached | Output | Runs | EUR per run | tokens/s | s per call |
|---|---|---|---|---|---|---|---|
| fireworks/serverless | 0.300 | 0.0060 | 1.20 | 29 | 0.0294 | 125 | 5.0 |
| deepinfra/fp8/flex | 0.078 | 0.0024 | 0.235 | 35 | 0.0062 | 52 | 9.2 |
| sail-research/fp4/us | 0.020 | 0.0010 | 0.20 | 23 | 0.0033 | 109 | 5.1 |
| relace/fp4 | 0.080 | 0.0060 | 0.10 | 6 | 0.0063 | 153 | 3.0 |
| sail-research/fp4 | price changed, no exact fit | | | 17 | 0.0047 | 112 | 3.9 |
| ionstream/flex | 0.078 | 0.0023 | 0.233 | 3 | 0.0027 | - | - |

The whole of 1017 cost EUR 1.27 for runs and about EUR 0.04 for housekeeping calls. Fireworks made 67 % of it with 23 % of the tokens. That was
W46 and W47. **At today's prices one run costs about half a cent. Time and failed work cost more than tokens.**
Where the prices fit (not sail-research/fp4): fresh prompt about 72 % of the money, output about 19 %, cached prompt about 9 %.
fp4 and flex are cheaper, partly quantised hosts. We have no quality comparison between them.

**Where the 5.65 M fresh prompt tokens come from (trace):**

| Reason | Calls | Fresh tokens | Share |
|---|---|---|---|
| New content, prefix hit | 944 | 2.37 M | 42 % |
| Later call, part of the known prefix missed | 107 | 1.73 M | 31 % |
| First call of a run | 90 | 1.18 M | 21 % |
| Later call, nothing from the cache | 17 | 0.37 M | 7 % |

- 124 of 1 068 later calls (12 %) lost cached prefix. In 27 of them our context ladder had changed the history (0.61 M tokens billed again).
  In 97 the history only grew and the tool list was the same (1.22 M). 122 of 124 came less than 60 s after the call before.
  GUESS: these 97 are routing to another machine of the provider.
- The number of tools never changed between two calls of a run. So `search_tools` did not break the cache.
- First call after a pause of 2 h or more: 1 % from the cache (73 runs). After less than 10 min: 83 % (7 runs, small).

**Tool results by tool.** "Carried" = size times the number of later calls in the run. It is an upper limit, because the ladder removes old results.

| Tool | Results, once | Carried | Share of carried |
|---|---|---|---|
| `search_email` | 1.10 M tokens | 13.0 M | 57 % |
| `web_search` | 0.21 M | 2.6 M | 11 % |
| `web_fetch` | 0.20 M | 2.2 M | 10 % |
| `run_command` | 0.10 M | 1.5 M | 7 % |
| `read_tool_result` | 0.08 M | 1.4 M | 6 % |
| `read_email` | 0.09 M | 1.1 M | 5 % |

- `search_email` made all 107 results above 20 000 characters. 269 of 331 results with both fields have the same data in `content` and in
  `structured`. In 54 more, `content` was cut, so we could not compare. `read_email`, `list_folders`, `update_email` and `read_attachment`
  have the copy in every result (218 of 218). The copies are up to 4.1 M carried tokens, 9 % of all prompt tokens (upper limit).
- The code still does this (`mcp_client.py:2815-2825`). Since 2026-12-02 the spill (`tool_spill.py`) limits the damage: later results are about 5 k characters
  in the prompt. But the JSON is still written twice, so more results are cut and more `read_tool_result` calls follow (30 calls, 5 runs).

**Housekeeping calls.** 3 context summaries of 262 k to 334 k prompt tokens went through on 1017 (0.90 M tokens, 98 % of the housekeeping prompt on 1017).
Each returned exactly 512 tokens. On 0731 almost every one did too. 512 is the cap in
`BackendModelClient.cheap_clone` (`backend.py:988`), so the ten-field summary was cut. From 2026-12-08 on 16 requests got
`request_too_large`: the API takes 1 MB of text. `AuxSummarizer.summarize` (`context.py:447`) does not split or limit the transcript.
The failure repeats on almost every day with runs. Each try takes about 3.4 s and sends more than 1 MB over the user's uplink.

## 7. Time

| 91 runs of 1017 in the trace | Seconds | Share of wall |
|---|---|---|
| Wall time | 13 086 | 100 % |
| Model calls | 7 538 | 58 % |
| of this: wait for the first frame | 4 608 | 35 % |
| Tools (sum; parallel calls overlap) | 4 852 | 37 % |
| Context ladder | 113 | 0.9 % |
| Runtime, model and connector start | 105 | 0.8 % |

- One model call: 4.6 s at p50, 16.2 s at p95. First frame: 2.7 s and 11.3 s.
- 86 % of the tool time is shell: `run_command` 2 375 s, `python` 1 797 s. The 16 slowest shell calls hold 2 882 s.
  Most of them belong to media work on one day.
- `web_search` needs 0.8 s, `search_email` 0.4 s, `web_fetch` 0.25 s at p50. They do not matter.
- Parallel calls: 618 of 1 199 turns with tools (52 %) had two or more calls. 1017 does use them. GLM: 25 of 1 535 turns.

## 8. Tools that nobody uses

In W51 and W52 a call declared 34 tools with 5.2 k tokens on average (size / 4; 183 calls). **2.1 k tokens (41 %) belong to tools that 1017
never called** in 113 runs. Sizes are the average per call:

`memory` 260, `create_sidekicks` 192, `search_chats` 176, `mail_send` 166, `rename_self` 153, `set_appearance` 133, `mail_read` 114,
`send_file_to_user` 111, `mail_wait` 108, two sign-in placeholders of connectors 174, `send_file_to_agent` 82, `ask_agent` 81, `mail_reply` 78, `share_file` 74, `fetch_file` 74.

Almost never used: `dashboard` (566 tokens, the biggest one; 1 good call), `read_document` (200, 3 calls), `send_message` (183, 2 calls),
`skill` (112, 3 calls), `list_dir` (60, 1 call).
- The weight is cached after the first call. 2.1 k tokens on 1 300 calls cost only about 2 cents in total at the cached fireworks price. So the money is
  small. The gain is less choice for the model, and a shorter first call.
- "Never used" is no proof of "not needed": `mail_send` and `send_file_to_user` are rare by nature. Hide them behind `search_tools`, do not delete them.
- The schema grew from 4.3 k (W47) to 5.3 k (W52) runtime tokens.
- `search_tools` works: 55 calls, 0 failures, 0 unknown tools on 1017.

## 9. 1017 against 1214

There is **no answer** in our data: 1 301 model calls on 1017, 0 on 1214. The app default changed on 2026-12-15 (`53aedb258`). The host default and the
stored agent models did not. `docs/agents/AGENT_MODEL.md` says that a stored model wins over the app. Every statement about
1214 must come from the bench or from new runs. For a tool-error rate of about 10 % you need about 1 350 calls per model to see a change to 7 %
(80 % power, 5 % level, calls taken as independent; calls of one run are not, so take more). A few days of use are not enough.

Between providers and weeks of 1017 the task mix also changed. So we do not compare error rates by provider.

## 10. Against the bench of 2026-10-27

| | 2026-10-27 (147 runs, GLM) | Now (113 runs, 1017) |
|---|---|---|
| Wall p50 / p95 | 12.2 s / 163 s | 58 s / 470 s |
| Model wait per run p50 / p95 | 8.8 s / 67 s | 37 s / 277 s |
| Model wait per call p50 / p95 | 3.8 s / 6.5 s | 4.2 s / 9.1 s |
| Tool time p50 / p95 | 0.6 s / 26 s | 12.9 s / 158 s |
| Prepare p50 / p95 | 43 ms / 1.7 s | 427 ms / 5.8 s |
| Cached share | 34.5 % | 86 % |
| Schedules answered from history | 10 of the last 12 | 0 of 72 |
| Mail automation, prompt tokens per run | about 60 k | 630 k (34 runs, 14.2 calls) |

- Runs are longer because the tasks are bigger. A call is only a little slower.
- Two goals of October are reached: fired runs check again, and the cache works inside a run.
- The mail automation is again the biggest token sink: 34 runs hold 45 % of all prompt tokens. In October the cause was old history. Now it is
  fat search results inside the run.
- Prepare is ten times slower at p50. It is still below 1 % of the wall time.

## 11. The ten problems that cost the most

Order: our judgement of lost runs first, then wasted turns, then tokens. Files are in `agents/runtime/src/chuk_agents_runtime/` if there is no other path.

| # | Problem | Number | Where a fix goes |
|---|---|---|---|
| 1 | A provider error kills all scheduled runs for days, and no status is stored | 12 runs, 4 days, 100 % of runs | `model_fallback.py`, `model_retry.py`; status and code into the reason: `agents/executor/.../executor.py:857`; `loop.py` for the trace |
| 2 | The host does not run the model that we optimise for | 0 of 1 301 calls on 1214 | `backend.py:72` and `:642`, `memory_gateway.py:77`, stored `agent_model` rows |
| 3 | Object parameters without properties come back empty | 44 of 45 `dashboard` calls, 1.09 M prompt tokens | `dashboard.py:661`, `chat_documents.py`; a schema test in `registry.py` |
| 4 | The context summary is too big to send, or it is cut at 512 tokens | 16 of 19 big ones failed; the other 3 cut | `context.py:447`, `backend.py:988` |
| 5 | MCP results have the same data twice | up to 4.1 M carried tokens (9 %) | `mcp_client.py:2817` |
| 6 | Mail search results are too fat | 57 % of the carried result tokens | `mcp_client.py` (drop empty fields, shorten previews), `tool_spill.py` |
| 7 | Cached prefix lost inside a run | 124 of 1 068 calls, 1.83 M tokens billed as fresh | `context.py` (27 calls), `model_routes.py` / API routing (97 calls) |
| 8 | Guessed URLs | 22 of 84 give 404 | `web_fetch.py` (error text: search first), `prompt.py` |
| 9 | The same wrong `cd` in each scheduled run | 23 failures in 20 runs, 16 lost turns | `shell_tools.py` (name the real directory in the error), `automations.py` (keep one correction per task) |
| 10 | Tool list with unused tools | 2.1 k of 5.2 k tokens on each call | `tool_search.py`, `registry.py` (defer them) |

Not in the list, because they are fixed or gone: escalation arguments (20 failures, the last kind on 12-11), the 502 of web search (33, the last on 11-30).

## 12. What to change

| Idea | Source | Our file | Status today (checked) | Expected effect on DeepSeek | Effort | Priority | Licence |
|---|---|---|---|---|---|---|---|
| Declare properties for each object parameter; a unit test refuses an object without them | section 3.1 | `dashboard.py`, `chat_documents.py`, `registry.py` | missing | removes half of the invalid arguments, if the GUESS is right | S | P1 | own code |
| End the turn loop when the same failing call comes back 5 times: remove the tool for this run | section 3.1 | `loop.py:2209` | only notes at 3, 5, 8 | 17-call chains stop at 5 | S | P1 | own code |
| Store HTTP status and error code of a failed run, keep them in the trace | section 2 | `executor.py:857`, `telemetry.py` | class name only | the next outage has a cause | S | P1 | own code |
| Move host default, aux default and stored rows to 1214, or decide not to | section 9 | `backend.py`, `memory_gateway.py` | 1017 | makes this study possible for 1214 | S | P1 | own code |
| Summarise in blocks below the API limit; raise the output cap | section 6 | `context.py`, `backend.py` | one request, 512 tokens | long chats keep their facts | M | P1 | own code |
| Send `structured` only when `content` is empty or different | section 6 | `mcp_client.py` | both always | smaller mail and calendar results | S | P1 | own code |
| On 404 say "this URL did not come from a result; search first" | section 3.2 | `web_fetch.py` | HTTP number, sometimes a hint | fewer 404 turns | S | P2 | own code |
| Put rare tools behind `search_tools` | section 8 | `registry.py` | declared on each call | about 2 k tokens less | S | P2 | own code |
| Write `loss of cached prefix` into the trace with the reason | section 6 | `telemetry.py`, `context.py` | must be computed | shows provider or ladder at once | S | P3 | own code |

## 13. Open questions

- The cause of the outage 2026-12-18 to 12-21. The API server log can have it.
- Whether the empty object comes from fireworks only, from 1017 only, or from every host with grammar decoding. All 45 calls used one provider.
- Whether answers were correct. We counted form, not truth.
- The tool definitions in the trace were readable for 577 of 1 170 calls. The other half is probably cut at the attribute limit (65 k characters).
- The trace begins on 2026-11-16. Reasoning and cache numbers per call do not cover W46.
- Error classes come from patterns in the results. We checked them on masked samples. A tool that reports a failure in plain text can be missed.

## 14. Run it again

`_scratch/deepseek-research/17/run_all.sh` takes a new copy, prints all tables and deletes the copy and the parsed cache.
`KEEP=1` keeps them for more questions. The scripts print counts only, but `endings2.py` prints six masked answer tails: do not publish its output.
The folder is not in git.
