# 18: Live tool-call tests with DeepSeek V4.1 Flash 1214

Date: 2026-12-23, 17:38 to 18:06 CET. Host: melious.ai (`https://api.melious.ai/v1`,
OpenAI-compatible, `location: FR`). Model: `deepseek-v4.1-flash-1214` only. No stream.
400 requests, all HTTP 200, all paid by the flat plan.

**One host does not stand for all hosts.** The parser, the effort mapping, the cache and the
speed belong to the host. Our product reaches the model through other hosts. Repeat the tests
there before you call a result general.

## 1. Result

1. **Thinking off breaks a hard step.** Step 6 of a chain: off 3/15 right, low 13/15, high 15/15.
2. **An error text that says the next step helps.** 15/15 recover. With a bare text 8/15 recover.
   All the loss is in the cases where the model can not know the valid form.
3. **`max` was the same prompt as `high` on this host.** The cache data shows it (15/15).
4. **The number of tools did not cause wrong picks.** 5, 20 and 60 tools: 0 wrong tools in 45.
5. **The schema shape did not matter.** Flat, nested, strict, action field: 74/75 right, 75/75 valid.
6. **Strings with hard characters: 43/45 byte-exact.** Both failures put a backslash before quotes. The JSON was
   valid, so nothing reported the damage.
7. **Parallel calls are already right.** 45/45 independent, 0/30 guessed ids. A prompt line adds nothing.
8. **Reasoning passback saves work.** Without it: 72 more thinking tokens in the next step.

## 2. Method

- Program and raw data: `_scratch/deepseek-research/18/` (local, not in git): `tasks.py`, `run.py`,
  `multi.py`, `analyse.py`, `detail.py`, `results.jsonl` (392 rows), `voided.jsonl` (3), `probe.jsonl` (5).
- All tasks, names and tool results are made up. At most 2 requests ran at a time.
- Baseline: `reasoning_effort: high`, no temperature, `max_tokens` 8000. One variable changes per test.
- 15 repeats per cell. The same 15 tasks go to each cell of a test, so cells can be compared in pairs.
- Intervals are 95 % Wilson. p values: Fisher (two groups), and an exact sign test on the pairs.
- **What 15 repeats can show:** 15/15 has the interval 80 to 100 %. A difference below about
  35 points is noise here. "No difference found" does not mean "equal".
- A program checks each answer. I read all failed answers by hand.
- All marks below are MEASURED on this host, if no other mark is given.

Changes during the work, so that you can judge them:

- After a pilot with one repeat per cell, one task was ambiguous ("next Friday"). I made it clear
  and ran it again. The 3 old rows are in `voided.jsonl` and in no table.
- The cell "weight first" (3.4) and the split "looked first" (3.1) came after I saw the data.
- To pay for "weight first", I cut the cache test to 2 requests.

## 3. Findings

### 3.1 Number of visible tools

15 tasks. Each set holds the right tool and its 4 nearest relatives (for example `file_write`,
`file_append`, `file_copy`, `file_move`). Only the number of other tools grows.

| Tools | Prompt tokens | Exactly the expected call | Looked first or also | Wrong tool | Valid arguments |
|---|---|---|---|---|---|
| 5 | 640 | 12/15 (55-93 %) | 3 | 0 | 15/15 |
| 20 | 1,678 | 11/15 (48-89 %) | 4 | 0 | 15/15 |
| 60 | 4,392 | 10/15 (42-85 %) | 5 | 0 | 15/15 |

- 5 against 60: p = 0.68. This is noise.
- All 12 misses are a careful read. The model reads the order before a refund, the stock before
  a correction, the log file before an append. That is good behaviour, not a wrong pick.
  I made this split after I saw the data.
- The tasks were short and clear. A test with vague tasks or a long history can end differently.

### 3.2 Schema shape

One task (create an event with optional place, repeat and reminder) in five shapes.

| Shape | All values right | Valid against the schema | Prompt tokens | Output tokens (median) |
|---|---|---|---|---|
| Flat, 10 fields, 5 optional | 15/15 (80-100 %) | 15/15 | 604 | 228 |
| Nested objects and object array | 15/15 | 15/15 | 654 | 206 |
| Nested, `strict: true`, optional = null | 15/15 | 15/15 | 728 | 217 |
| One tool with `action` | 14/15 (70-99 %) | 15/15 | 662 | 250 |
| Four separate tools | 15/15 | 15/15 | 767 | 221 |

- The one miss: the model called `action: list` for the day and `action: create` in the same turn.
  The create call was right. It is not an error of the shape.
- The model invented no optional value in 75 calls, and all enums were right ("every week" became `weekly`).
- The host accepts `strict: true`. I can not say that it enforces it: the model was right without it.

### 3.3 String arguments with hard characters (388 to 574 characters)

"Save this text, keep every character." The text has quotes, backslashes, tabs, trailing spaces,
JSON in HTML, JSON in JSON, and fake closing tags such as `</parameter>` and `</tool_call>`.

| Text | Byte-exact | Valid JSON arguments | Thinking tokens, median (max) |
|---|---|---|---|
| Python code | 15/15 (80-100 %) | 15/15 | 861 (3,075) |
| HTML with JSON and fake tags | 14/15 (70-99 %) | 15/15 | 341 (1,529) |
| Prose with Unicode and a table | 14/15 (70-99 %) | 15/15 | 793 (2,568) |
| All | 43/45 (85-99 %) | 45/45 | |

- Both failures have one form: `class=\"card\"` in place of `class="card"`. The model escaped the
  quotes one time too many. The arguments parse, the tool says "ok", and the file is wrong.
- The log keeps only the first difference of each failure. I do not know if all quotes had it.
- The fake closing tags did not break the parser of this host. The typo and the wrong JSON that
  I put in on purpose stayed as they were.
- Both failures are in runs with long thinking (2,164 and 1,529 tokens). Two cases prove nothing.
- Copying is expensive: the model thinks for 300 to 900 tokens before it writes. GUESS: it
  rehearses the text. An edit tool that sends only the change avoids this.

### 3.4 Thinking levels in a chain

A chain of 6 dependent calls: customer, orders, order lines, stock, carriers, shipment. Calls 1 to 5
and their results were given. The model made call 6, which needs all results before it: the
right order, the warehouse with all units, the total weight, the cheapest carrier that fits.
**This measures one hard step at depth 6. It does not measure errors that add up over a chain.**
Full chains for 4 levels need 360 requests or more, which was not possible.

| Effort | All 5 arguments right | Thinking tokens (mean) | Output tokens (mean) | Seconds (mean) |
|---|---|---|---|---|
| none | 3/15 = 20 % (7-45) | 0 | 152 | 0.8 |
| low | 13/15 = 87 % (62-96) | 239 | 356 | 1.5 |
| high | 15/15 = 100 % (80-100) | 244 | 367 | 1.5 |
| max | 15/15 = 100 % (80-100) | 246 | 368 | 1.9 |

- none against low: p = 0.001 (pairs 1:11, p = 0.006). none against high: p < 0.001 (pairs 0:12).
- low against high is noise. All three levels thought for the same length here.
- With thinking off, the tool was right in 14/15. The values were wrong: the carrier in 10, the weight in 5.
- **Field order.** Without thinking, the model writes `carrier_id` before it has the weight. So I
  put `weight_kg` first and ran the 15 tasks again: 6/15 (20-64 %) against 3/15, p = 0.43, **noise**.
  Wrong carriers went from 10 to 5 (p = 0.14), wrong weights from 5 to 7. Field order is not a repair.

**`max` is `high` on this host (inferred from the cache).** The effort number is the first text of the
prompt (report 02, section on the prefix). A different effort must therefore miss the cache.

| Request, sent in the order low, high, max | Cached tokens of about 1,487 |
|---|---|
| `high`, after `low` with the same body | 256 to 768, never 1,280 |
| `max`, after `high` with the same body | 1,280 in 15 of 15 |

So `low` and `high` are different prompts. `max` and `high` share at least the first 1,280 tokens.
Read the `max` row as a second `high` row (together 30/30). This says nothing about real `max`.

### 3.5 Parallel calls

| Task | Prompt | Right | Interval |
|---|---|---|---|
| 3 independent lookups | no hint | 15/15 | 80-100 % |
| 3 independent lookups | "Use few rounds ... Call independent tools in the same round." | 15/15 | 80-100 % |
| 3 independent lookups | that line and "Do one step at a time. Read the tool result before the next step." | 15/15 | 80-100 % |
| 2 dependent calls | no hint | 15/15 | 80-100 % |
| 2 dependent calls | "Use few rounds ..." | 15/15 | 80-100 % |

- Independent: always 3 calls in one turn. Dependent: always the first call alone, no guessed id (0/30).
- Both lines are in our prompt (`prompt.py`, lines 48-50) and seem to conflict. No harm was visible.
- Limit: 2 to 3 calls and short tasks. I did not test 10 calls or a long history.

### 3.6 Errors

The history holds one failed call. The answer is bare (`KeyError: 'urgent'`) or says the next step.

| Case (3 repeats each) | Bare | Next step |
|---|---|---|
| Name in place of an id; a list tool exists | 3/3 | 3/3 |
| Wrong date form | 2/3 | 3/3 |
| Too many rows; the limit is not in the schema | 0/3 | 3/3 |
| Wrong path; a list tool exists | 3/3 | 3/3 |
| Unknown value; the valid ones are not in the schema | 0/3 | 3/3 |
| All | 8/15 = 53 % (30-75) | 15/15 = 100 % (80-100) |

- p = 0.006, pairs 0:7, p = 0.016. These are 5 cases with 3 repeats, not 15 different cases.
  The p value is therefore too good. The direction is clear, the size is not.
- The model never gave up (0/30). When it can look something up, it does so with a bare error too.
- When it can not know the rule, it guesses: `urgent` became `Urgent` (3/3), and the same 200 rows
  were asked again with `offset: 0` (3/3).

### 3.7 Reasoning passback

Turn 1: the model works out a number of guests and a money limit, then calls `list_offers`. That call
does not carry the numbers. Turn 2 needs them. The history has its real `reasoning_content`, or not.

| | With | Without | Without needs more in |
|---|---|---|---|
| Right booking | 15/15 (80-100 %) | 14/15 (70-99 %) | noise |
| Thinking tokens (median) | 139 | 201 | 14 of 15 pairs (median +72) |
| Output tokens (median) | 217 | 312 | 14 of 15 pairs (median +97) |
| Seconds (median) | 0.90 | 1.40 | 14 of 15 pairs |
| Prompt tokens (median) | 906 | 756 | 0 of 15 pairs |

- 14 of 15 pairs: p = 0.001. The model works the numbers out again.
- Passback is cheaper too: about 141 more input tokens cost less than 97 more output tokens.
- This host accepts a history without `reasoning_content`. There was no HTTP 400. Another host can refuse it.
- In 14 of 15 cases turn 1 had no visible text. Without passback the numbers are gone.

### 3.8 Prefix cache

- The host caches and reports it: `usage.cached_tokens` and `usage.prompt_tokens_details.cached_tokens`.
  I did not see DeepSeek's own field `prompt_cache_hit_tokens`.
- All hits are multiples of 256 tokens.
- One long pair, 4 s apart: 6,766 tokens with 0 cached, then the grown history with 6,656 of 6,828 cached.
- Price from `billing_cost`: 3 energy per 1,000 input tokens, 0.3 cached, 12 output. Cached input costs one tenth.
- The cache is not reliable. 15 requests with the same 60 tools: only 5 got the 4,096 tokens
  that they share. GUESS: several machines, and no fixed route for a session.

### 3.9 Speed

Median 1.1 s per answer, 95 % below 4.7 s. Two answers took 33 s, and the first request of the
session took 24 s. These were not longer than the others. A short timeout would hit them.

## 4. Our tool layer

I ran the real `ToolRegistry` with bad calls (`offline_registry.py`, no network), at commit `4aae2cb2a`.

| Bad call | What the model reads today (`registry.py`, `_dispatch`) |
|---|---|
| Required field missing | `TypeError: <function>() missing 1 required positional argument: 'seats'` |
| Unknown field | `TypeError: <function>() got an unexpected keyword argument 'chairs'` |
| Value outside the enum | no error here; the tool gets the value |
| Array or object sent as a JSON string | no error here; the tool gets the string |
| Integer as a string, top level | repaired |
| Integer as a string, in a nested object | not repaired |
| Unknown tool | `unknown tool: reserve_room`, with no near name |

The first two are bare errors with Python words. They do name the field. The enum case is the
worst in 3.6: the tool must catch it, and its text must list the valid values. In the live test
the model made none of these mistakes (75/75 valid), so they are rare for clear tasks.

What the results mean for the design:

- **Tool search** (`tool_search.py`): I found no accuracy reason to hide tools up to 60. The reason is
  cost: 55 more tools are 3,750 tokens. That is 11 energy per round without the cache and 1 with it.
  Hiding also costs a round for the search. The default "always hide" is a cost choice, so
  decide it with the cache rate of our real hosts.
- **`strict=False`** (`pai/tools.py`): fine for this model.
- **Tools with an `action` field** (goal, subagents, dashboard, skills): no reason to split them.
- **Passback** (`pai/model.py`): right as it is.
- **Aux model with effort `none`** (`backend.py`, `DEFAULT_AUX_REASONING_EFFORT`): I tested tool calls
  with several conditions, not summaries. For work that compares or calculates, `none` is a risk.
- **`write_file`** (`tools.py`): it returns path and bytes. An escaping fault stays invisible.

## 5. What to copy

"Source" is the test in this report. No foreign code is needed, so there is no licence question.

| Idea | Source | Our file | Our status today (checked) | Expected effect on DeepSeek | Effort | Priority | Licence |
|---|---|---|---|---|---|---|---|
| Check required, unknown and enum fields before the tool runs. Answer with the field, the valid values and "send the call again" | 3.6 | `registry.py` `_dispatch` | Missing: Python `TypeError`, no enum check | Fewer blind retries | S-M | P1 | own |
| Rule for tool errors: say the limit or the valid form, and name the tool to call next. Test it over all tools | 3.6 | all tool handlers | Mixed: `write_file`, `call_user` and the timeout do it; `{type}: {text}` for all exceptions | 53 % to 100 % in the test cases | M | P1 | own |
| No tool loop with thinking off. Use at least `low` | 3.4 | `model_routes.py`, `run_modes.py`, `backend.py` | Not blocked. Main effort comes from the setting; aux default is `none` | Large in hard steps (20 % to 87 %), about 0.7 s more | S | P1 | own |
| Put limits and formats in the schema (maximum, format, enum) | 3.6 | tool schemas | Not checked per tool | Stops the error before it occurs | M | P2 | own |
| After a write, warn when quotes have an extra backslash, or run a syntax check for known file types | 3.3 | `tools.py`, `file_edit.py` | Missing | Finds a silent fault of about 4 % (1-15 %) in copied text | S-M | P2 | own |
| Measure the cache rate per host, keep one host per session | 3.8 | `cost.py`, host routing | Hits are counted; the route per session is not checked here | Up to 10 times cheaper input | S | P2 | own |
| Test per host if `max` differs from `high` (send both, look at the cached tokens) | 3.4 | `backend.py` `clamp_reasoning_effort` | Trusts the model list | The user gets the level that the app shows | S | P2 | own |
| Repair arrays and objects that arrive as a JSON string | 4 | `registry.py` `_coerce_one` | Missing | Not seen in 75 calls | S | P3 | own |
| Join the two prompt lines on rounds and steps | 3.5 | `prompt.py` 48-50 | Two lines that seem to conflict | None measured; only clearer | S | P3 | own |

## 6. Open questions

- All other hosts, above all the ones that our product uses.
- Real `max` effort. This host seems not to send it.
- Errors that add up over a full chain. Only step 6 was tested.
- Really long strings (whole files of several thousand characters). Mine had at most 574.
- Long histories (50,000 tokens and more), vague tasks, more than 60 tools, more than 3 parallel calls.
- Streaming. Our loop streams; these tests did not. A parser can behave differently there.
- If the host enforces `strict`. This needs a prompt that makes the model break the schema.
- If the extra backslash comes from the model or from the parser of the host. Only a host with raw output can show it.
- If a changed prompt start or tool list drops the cache here. That part was cut for budget.
- The effect of effort on the length of thinking. The task was short, and all levels thought the same length.
