# 02 DeepSeek tool-call format (DSML), parser bugs, reasoning passback

Date: 2026-12-23. Evidence marks: MEASURED, DOCUMENTED, REPORTED, GUESS.
"Encoder" is `encoding/encoding.py` in the Hugging Face repo of the model. "Recipe" is
https://github.com/deepseek-ai/deepseek-recipe (MIT, commit `935817c`, 2026-10-20). DeepSeek says
that the encoder is authoritative and that the Jinja template is only a reference (1214 model card).
`RT/` is `agents/runtime/src/chuk_agents_runtime/`, `API/` is the `api_server` repo.
Other sessions changed `RT/registry.py` and `API/routers/ai/openai_compat.py` during this work.
I say "pending" for changes that are in the working tree but not committed (19:20 CET).

## 1. Result

1. The model writes XML-like text (DSML). Strings are raw and have no escaping. A host parser makes the JSON.
2. The prompt text is the same in 1017 and 1214. New: marker text in user input and tool results is no longer a control token.
3. When a host parser fails, the call arrives as text in `content` with `finish_reason: "stop"`.
   **Our loop then ends the run and shows the raw markup as the answer** (MEASURED, 4.1). Nothing in our code knows DSML.
4. One leak stays in the history. The model copies it, so it leaks again. We store and replay leaks.
5. Our last step removes all tools. This rewrites the start of the prompt and turns the DSML parser off at the host.
6. The API server deleted `reasoning_content`. A fix is pending, but it has a hole: it also drops the empty value (5.2).
7. A cut answer (`finish_reason: "length"`) with some text counts as a finished answer in our loop.
8. Our schemas are simple and good for this format. The risk is in MCP schemas with `$ref` and in repair of wrong shapes.

## 2. What the model really sees

### 2.1 The full prompt (V4.1, thinking on, with tools) — DOCUMENTED

```
<｜begin▁of▁sentence｜><｜System｜>Reasoning Effort: 75 (range 1-100, the higher the value, the more thorough the reasoning)

{system prompt}

## Tools

You have access to a set of tools to help answer the user's question. You can invoke tools by writing a "<｜DSML｜ calls>" block like the following:

<｜DSML｜ calls>
<｜DSML｜ invoke name="$TOOL_NAME">
<｜DSML｜ parameter name="$PARAMETER_NAME" string="true|false">$PARAMETER_VALUE</｜DSML｜ parameter>
...
</｜DSML｜ invoke>
<｜DSML｜ invoke name="$TOOL_NAME2">
...
</｜DSML｜ invoke>
</｜DSML｜ calls>

String parameters should be specified as is and set `string="true"`. For all other types (numbers, booleans, arrays, objects), pass the value in JSON format and set `string="false"`.

If thinking_mode is enabled (triggered by <think>), you MUST output your complete reasoning inside <think>...</think> BEFORE any tool calls or final response.

Otherwise, output directly after </think> with tool calls or final response.

### Available Tool Schemas

{"name": "get_weather", "description": "...", "parameters": {...}}
{"name": "search", "description": "...", "parameters": {...}}

You MUST strictly follow the above defined tool name and parameter schemas to invoke tool calls.
<｜User｜>What's the weather in Beijing?<｜Assistant｜><think>{reasoning}</think>{content}

<｜DSML｜ calls>
<｜DSML｜ invoke name="get_weather">
<｜DSML｜ parameter name="location" string="true">Beijing</｜DSML｜ parameter>
<｜DSML｜ parameter name="days" string="false">3</｜DSML｜ parameter>
</｜DSML｜ invoke>
</｜DSML｜ calls><｜end▁of▁sentence｜><｜User｜><tool_result>{result 1}</tool_result>

<tool_result>{result 2}</tool_result>

{user text that follows}<｜Assistant｜><think>
```

Source: https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1214 `encoding/encoding.py`
and `encoding/tests/test_output_1.txt`, commit `1589eba`, 2026-12-14.

Facts that matter for a harness (all DOCUMENTED, encoder and recipe agree unless noted):

1. **Order in the prefix:** effort line, system prompt, tool instructions, tool schemas, response
   format, history. So the effort is the FIRST text. A change of effort inside a session
   breaks the whole prefix cache.
2. **Tool schemas are plain JSON, one tool per line, in the order of the request.** The JSON has
   the key order that we send. No feature is removed: `$ref`, `$defs`, `anyOf`, `enum`, `default`
   and nested descriptions all reach the model as text. (`strict` is the exception, see 3.)
3. **`tool_call_id` never reaches the model.** Neither does the tool `name` on a result, nor an
   error flag. The model matches results to calls only by order. The encoder sorts the results into the call order.
   An unknown id sorts as the first call.
4. **A tool result is a part of a user turn:** `<｜User｜><tool_result>…</tool_result>`. A user
   message that follows a tool result is joined to the same turn with one blank line.
   An injected `[clock]` or steering row after a result looks to the model like user text.
5. **String arguments are raw text.** There is no escaping. Newlines, quotes, `<`, `&` and
   backslashes stand as they are. All other types are JSON with `string="false"`.
6. **Bad arguments in history are not repaired.** If `function.arguments` is not a JSON object,
   the encoder writes ONE parameter: `<｜DSML｜ parameter name="arguments" string="true">{raw text}`.
   The model then sees a call with a parameter that no tool has. See 4.3.
7. **`tool_choice: "none"` removes the tool block from the prompt.** In the recipe it also drops
   all old reasoning (test `earlier_reasoning_is_rendered_only_with_tools`). The full prefix
   cache is lost. A named choice removes all other tools from the prompt. `required` or a named
   choice in thinking mode gives 400 "Thinking mode does not support this tool_choice".
8. **A system message in mid-conversation** becomes `<｜System｜>{text}` at its place. It counts as
   a new user turn and it can carry tools. The recipe writes these as
   `### Updated Tool Schemas` + JSON lines. This works on the Messages and Responses endpoints
   (`defer_loading`). Chat Completions has no such field; it drops or ignores `tools` on a
   message (recipe issues #65, #66, 2026-11-05).
9. **V4 differs:** the recipe moves every system message of a V4 request to the top.
   On V4 a mid-conversation system row breaks the cache. On V4.1 it does not.
10. `latest_reminder` is a real role: `<｜latest_reminder｜>2026-02-21,Saturday,Guangzhou,App,Chinese`.
    DeepSeek uses it for date and locale. The Chat Completions schema of the recipe accepts it.
    Of several consecutive reminders only the first one is kept.
11. Effort names: `none` = thinking off, `minimal`/`low` = 50, `medium`/`high`/`xhigh` = 75,
    `max`/`ultra` = 100. So `medium`, `high` and `xhigh` are the SAME prompt.
12. Tool names must match `^[a-zA-Z0-9_-]+$`, and must be unique. Server limits on sampling: with
    thinking on, the recipe sets `temperature` to 1.0 and `top_p` to at least 0.95.

### 2.2 Versions

| | V4 (04/2026, 0731, Pro 0813) | V4.1 Flash, 1017 | V4.1 Flash 1214 |
|---|---|---|---|
| Block tag | `<｜DSML｜tool_calls>` | `<｜DSML｜ calls>` | same as 1017 |
| Inner tags | `<｜DSML｜invoke`, `<｜DSML｜parameter` | `<｜DSML｜ invoke`, `<｜DSML｜ parameter` (space) | same |
| Effort | English text block, only for high/max | number 1-100 | same |
| System token | none | `<｜System｜>` | same |

**1017 to 1214: the prompt text did not change.** DOCUMENTED (own diff of both
`encoding.py` files and of the 5 golden prompt files: the golden files are identical). What changed:

- `tokenize_prompt()`: marker spellings in user text and tool results are now encoded as normal
  text, not as control tokens. A `</think>` in a web page can no longer close the reasoning.
  The hosted DeepSeek API did this before (recipe issue #5, 2026-09-11, MEASURED by token count).
  A third-party host that calls `tokenizer.encode(prompt)` on the string still has the hole.
- The Jinja template now keeps images inside tool results.
- Behaviour, not format: the 1214 card says that the model uses parallel tool calls to
  "substantially reduce tool-call round trips". So all parser bugs with parallel calls matter more now.

## 3. What follows for tool design

| Topic | What happens below the JSON API | Rule | Mark |
|---|---|---|---|
| Long text, code | Raw between the tags. No JSON escaping by the model. Cheap and safe | Make big text a TOP-LEVEL string parameter. Never put code inside an object or array: there the model must escape it as JSON | DOCUMENTED format, GUESS on quality |
| Text that contains `</｜DSML｜ parameter>` | Text parsers cut the value there, and the JSON stays valid. A half file is written with no error (dynamo #19076, recipe #67, TensorRT #21014, sglang #57233). Token-level parsers are safe | Agents that work on DSML files (like this report) are at risk. Compare written size with intent | MEASURED by reporters |
| Trailing newline | SGLang V3.2/V4 parsers stripped it (sglang #41317, fixed 2026-11-25, PR 53065). V4.1 keeps it | `write_file` can add a final newline for source files | MEASURED |
| Nested objects, arrays | JSON with `string="false"`. Good up to moderate depth. Seen faults: Python literals (`True`, `None`), single quotes, trailing commas (pico-dgx-ds4 PR 62) | Keep one level if possible. Accept Python literals in repair | REPORTED |
| Numbers, booleans | `string="false"`. If the model writes `string="true"`, you get `"5"` | Coerce from the schema | DOCUMENTED |
| A string that looks like JSON | If the model writes `string="false"` for JSON file content, a string field gets a dict | For a field of type string: turn dict or list back into JSON text | DOCUMENTED format; no published rate |
| Big integers | Ollama loses digits above 2^53 (ollama #20452, open) | Pass ids as strings | MEASURED |
| `NaN`, `1e999` | Can give invalid JSON (vllm PR 59585, open; sglang PR 59012, fixed) | Reject | MEASURED |
| Enum | Only text in the schema. No server checks it when `strict` is off | Check in the harness, list the values in the error | DOCUMENTED |
| Optional fields | The model leaves them out. Zero parameters is a legal call and gives `{}` | `{}` with required fields missing means "lost arguments". Say so in the error | DOCUMENTED |
| Null | The type is lost in some parsers: `null` and `"null"` change places (vllm PR 76825, open) | Do not give null a meaning. Leave the field out | MEASURED |
| `$ref`, `$defs` | The model sees them. vLLM does not resolve them: `7` becomes `"7"`, `[1,2]` becomes `["1","2"]` (vllm PR 71385, open) | Inline local `$ref` before sending. This also helps the model | MEASURED |
| `anyOf` | The model sees it. Host coercion often looks only at a top-level `type` | Prefer one plain type | DOCUMENTED |
| `strict: true` | Recipe drops standard `$defs`, some string formats and enum limits on nullable fields (#31, #35, #36, open). Mixed strict and non-strict tools give 400. SGLang can treat a missing `strict` as strict for forced calls (PR 51659) | Keep `strict: false`, as we do | DOCUMENTED |
| `minLength`, `maxLength` | With strict on SGLang they can cause HTTP 500 (PR 58116) | Say the limit in the description too | MEASURED |
| Parameter names | `context` and `context_back` in one tool broke llama.cpp streaming (#25796, closed) | No name that is a prefix of another | MEASURED |
| Names `arguments`, `input` | The model sometimes wraps all fields in one of them. Hosts unwrap these names only if the schema does not have them | Never use these two as own parameter names | MEASURED |
| Tool names | `bash` was called when only `shell` was offered, at 175k tokens on 1214, at 331k-428k on 1017 (MiaAI #297) | Use the names the model knows, or accept aliases | REPORTED |
| Order of tools | Printed in request order after the system prompt | Fixed order. Append new tools at the end | DOCUMENTED |

Report 18 measured flat, nested, strict and action-field schemas on 1214: no difference (74/75 right).
So the schema shape is a small lever. The parser and the repair are the bigger one.

## 4. Failures

### 4.1 What the damage looks like, and what our loop does

I ran the real `AgentLoop` with a fake SSE host that plays each damage (14 cases,
`_scratch/deepseek-research/02/probe_loop.py`, model id 1214, 2026-12-23 19:18). MEASURED for our side.

| # | Damage in the OpenAI JSON | Seen at | Our loop |
|---|---|---|---|
| A | Whole block in `content`, `finish_reason: "stop"`, no `tool_calls` | vllm #51914, #58057; MiaAI #296 (1214); AidenHQ #5228 (model not named) | **Not detected.** Run ends. The user sees the markup |
| B | Only closers: `"\n</｜DSML｜ invoke>\n</｜DSML｜ calls>"`, `stop` | vllm #73872: 3 of 5 leaks | **Not detected.** The closers are the answer |
| C | Block only in reasoning, `content` empty | llama.cpp #27613, dsh-dsml-guard | Repaired once by the empty-reply nudge (`RT/loop.py:1590`). A second time ends the run without an answer |
| D | Invalid JSON: `{"url": "` or `{"x": hello}` | vllm #62051; recipe parser (raw `string="false"` text) | Detected, error to the model. But the row is stored as `{}` (`RT/pai/convert.py:96`) |
| E | `{"arguments": {...}}`, `{"input": ...}`, also as a double-encoded string | sglang #38924, vllm PR 73524 | Not unwrapped. Before today a Python `TypeError`; pending: clear error |
| F | Translated key: `文件` in place of `file_text` | 1017 card discussion #83 (official API) | Same as E |
| G | Tool name that was not offered | MiaAI #297, sglang #44941 | Error `unknown tool: bash`. Pending: near names. `bash` finds no near name |
| H | `{}` for a call with required fields | vllm #62051 (cut call), recipe #61 | Error, no hint about lost arguments. The server logs it (`API/routers/ai/multiplex.py`, `_flush_tool_acc`) |
| I | Markup in the answer of a step without tools | MiaAI #296: same tokens as with tools, 100 % reproducible | **Not detected** |
| J | `finish_reason: "length"` with a parsed call | glm47/vLLM and others, vllm #62051 | Our server drops the calls (`_finalize`). The loop itself would run it |
| K | `length`, some text, calls dropped | our own route | **The short text ("I write the file now.") becomes the final answer** |
| L | One parallel call in `content`, the others parsed | vllm #73872: 1 of 5 | **Not detected.** The leaked call never runs. The leak is replayed and also shown |
| M | Block in reasoning, and another real call in the same turn | dsh-dsml-guard: 22 of 50 messages in one session, 7 lost calls | **Not detected.** The model believes that both calls ran |
| N | `</think>` inside `content`: `ink</think>rath` | ollama #17617: 193 equal calls, about 31M tokens | Not removed. `scrub_history` keeps a lone closer (`RT/think_scrubber.py:177`) |

Handled well today: calls without `index` (`_tool_acc_key`), arguments sent as an object
(`_tool_arguments_fragment`), missing ids, orphan and missing results on the socket route
(`API/chat/history_repair.py`; the `/v1/chat/completions` route does not call it), empty streams,
streams that break, repeated equal calls (`RT/loop.py:524`), numbers and booleans sent as strings.
One gap: two parallel calls to the same tool with neither `index` nor `id` still merge into one buffer.

### 4.2 The literal strings to detect

Seen in the wild (all with sources above or in the plugins below):

```
<｜DSML｜ calls>          <｜DSML｜tool_calls>      <｜DSML｜ tool_calls>    <｜DSML｜toolcalls>
<｜DSML｜tool_call>       <｜DSML｜ tool_call>      <｜DSML｜function_calls>
<｜DSML｜ invoke name="   <｜DSML｜invoke name="    <｜DSML｜ parameter name="
</｜DSML｜ parameter>     </｜DSML｜ invoke>        </｜DSML｜ calls>         </｜DSML｜tool_calls>
</｜DSML｜  parameter>    (two spaces: the value never closes, runs to max_tokens; dynamo #19065)
</｜｜DSML｜｜ invoke>     </｜｜DSML｜｜ calls>       ||DSML||   |DSML|         (gateway spellings)
</think>   <think>   <｜end▁of▁sentence｜>   <｜end of sentence｜>   <｜place▁holder▁no▁572｜>
```

Python pattern. I tested it on 11 leaks (all found) and 6 harmless texts (none found):

```python
BAR = r"[|\uFF5C]{1,2}"
LEAK = re.compile(rf"</?\s*{BAR}\s*DSML\s*{BAR}\s*(?:tool[_-]?calls?|function_calls|calls?|invoke|parameter)\b")
CODE = re.compile(r"```.*?(?:```|\Z)|`[^`\n]*`", re.S)   # skip quoted examples
```

For a stream, hold back a tail of 25 characters that can still become a tag. Also treat a turn as
broken when the visible text, without tags, is empty.

### 4.3 Why one leak becomes many

- MEASURED by the reporter (opencode #56352, V4.1 Flash, 1,011 messages): the same request leaked in
  4 of 5 runs with old `reasoning_content` and in 0 of 5 without. The reasoning contained old markup. Small sample.
- REPORTED (MiaAI #297, 1214 with 2.9-bit weights; the same for #296): a leaked block in the history is often repeated in the next turn.
- MEASURED (mlx-serve #2003, 1214, 2-bit weights with a changed layer): a host that leaks the `\n\n` before the block makes 2, then 4, then 6 newlines.
  We strip text on both sides in `response_to_row`, so this one can not grow for us.
- Same mechanism for bad arguments: we replay a broken call as `{}`. The model sees that it called
  the tool with nothing. The encoder has the other bad form: a parameter named `arguments` (2.1, item 6).
  GUESS: this teaches the wrapper fault of case E.
- Rate: vLLM #73872: 5 of 29,606 responses (0.017 %), 4 of 100 sessions, 4 of 5 above 90k prompt tokens.
  That is model V4.1 Flash, one deployment. I found no such count for 1214.
  A session of 300 steps with this rate has a 5 % chance of one leak (own calculation).

### 4.4 Per server

| Server | State on 2026-12-23 |
|---|---|
| vLLM | Open: #62051 (cut calls, `{}` or invalid JSON), #73872 (closers and headless parameters), #77139 (token check for the block tags is silently off), #48645 (no `</think>`: whole answer in reasoning), #48702 (cut arguments after type repair), PR 75792 (parallel calls use the wrong schema), #67988 (long call blocks the server for minutes), #74696 (call text vanishes when `tool_choice` is none) |
| SGLang | Uses recipe for V4.1 since PR 46780 (2026-10-27). Merged: PR 59011, 59012. Open: PR 58709 (unlisted tools pass), PR 58826 (markup when tools are off), #57233 (closer in a value drops the call without stream), #54740 (`enable_thinking` ignored), PR 48673 (stop before `</think>` must be an error) |
| llama.cpp | V4.1 support since 2026-10-19. #27613 closed: the output stopped inside a tag and then repeated itself through history |
| Ollama | #20452 open (big integers). #17617 open (`</think>` loop, V4 Flash cloud) |
| Dynamo | #19076 open (marker text in a value cuts the file). #19069 open (no V4.1 grammar) |
| TensorRT-LLM | #21014 open (same cut). #20989 open (30 s CPU for one 64k call) |
| Recipe / official API | #45: EOS before `</think>` gives reasoning only with `stop`; confirmed by DeepSeek. #69: the model sometimes skips thinking before a tool call; confirmed. #61 open: `<... parameter name="x" value="y"/>` becomes `{}` |

OpenRouter lists 67 endpoints for 1214 (own query, 2026-12-23). Each has its own parser and
version. So the harness must check the result; a "good parser" can not be assumed.

### 4.5 Model faults that are not parser faults

- **The turn ends after "Next step:"** with no call. Seen with V4 and, less often, V4.1 Flash (HF discussion #85, REPORTED).
  Our loop takes this as the final answer.
- **Thinking off is damaged on 1214 for very short prompts.** Counting 1 to 20: 21 of 25 wrong on 1214, 0 of 25 on 1017.
  With 28 prompt tokens or more: 0 of 16. (HF 1214 discussion #27, two Alibaba hosts, MEASURED.)
  Our aux calls run with thinking off. Their prompts are longer, so the risk is low. Do not send tiny aux prompts.
- **Endless thinking** ("Writing. Go. OK."): 5 of 100 on one fixed input, V4.1 Flash; 0 of 100 with a thinking budget of
  1,536 tokens (recipe #24, MEASURED; 7 and 8 more runs had transport errors).

## 5. Reasoning passback

### 5.1 The rule in the template — DOCUMENTED

- Request **with** tools: all old reasoning stays, for every turn. `drop_thinking` is off.
- Request **without** tools: only reasoning after the last real user message stays. Tool results are not a new user turn.
- A mid-conversation system message counts as a user turn.
- Missing reasoning becomes an empty block `<think></think>`. The official API can answer 400 instead:
  only for assistant messages AFTER the last user message, and not if the call id came from DeepSeek
  and marks "no thinking" (`reasoning_content.rs`). An empty string `""` counts as present.
- Thinking off: all old reasoning is dropped.

**Effect on the prefix cache.** With tools the history only grows, so the cache stays good. Dropping
reasoning in a stable way costs only the last turn. These changes cost the whole prompt or most of it:

| Change between two requests | First changed place |
|---|---|
| Effort, thinking on/off | line 1 of the prompt |
| System prompt | after the effort line |
| Tool added in the middle, removed, or schema text changed; `tool_choice` none or named | the tool block. All old reasoning goes too if no tool is left |
| New system or `[clock]` row at the end | nothing before it (V4.1) |

MEASURED (recipe #64, official API, thinking off): the change from `auto` to a named tool cut the cache hit from 95.1 % to 31.2 %.

### 5.2 Our side

- The runtime sends the field (`RT/pai/model.py:163`). The committed and deployed server (`6b2f514`) deletes it
  in `openai_messages_to_upstream`. I ran that function: the reasoning is gone. MEASURED. Reports 01, 03, 05, 16 found the same.
- **The pending fix has a hole.** It forwards the field only if `thinking.strip()` is not empty. But 1214 skips
  thinking before some calls, and Pydantic AI fills in `""` for exactly this case (`_map_messages`, "backfill").
  The server drops that `""` again. A strict host then answers 400. The new retry removes ALL reasoning
  and sends again, so a strict host answers 400 again. Fix: for DeepSeek with tools, keep `""` on every
  assistant turn that has `tool_calls`. DOCUMENTED from code; I did not test it on a paid host.
- **Passback and the leak filter belong together.** With the fix, leaked markup in reasoning is replayed too
  (case M). Clean the reasoning of a broken turn before it is stored.
- `RT/think_scrubber.py` says "only the newest turn's reasoning is replayed". This is true only for inline
  `<think>` text, and it is the opposite of the DeepSeek rule for the `reasoning` field. Correct the comment.

## 6. What to copy

| Idea | Source | Our file | Our status today (checked) | Expected effect on DeepSeek | Effort | Prio | Licence |
|---|---|---|---|---|---|---|---|
| 1. Leak guard: hold back a 25-character tail in the stream. On a leak in `content`, do not store or show it. Ask the model again (same request, max 2), then use another host. Count per host | `GoGoZeppeli-towa/dsh-dsml-leak-guard` (MIT), vllm PR 73873 (error 503 for the same case), AidenHQ PR 5230 (one retry was not enough) | `RT/loop.py` around 1590, `StreamMapper`; or the stream core in `API/routers/ai/multiplex.py`, which also helps the chat app | MISSING, no DSML in `agents/`, `lib/`, `API/` | No silent stop, no markup for the user, no copy effect | M | P1 | MIT |
| 2. Lost call in reasoning or next to real calls: tell the model which calls did NOT run. Only for blocks with a full parameter and no equal real call. Never repeat the markup in the note | `liufeicc/dsh-dsml-guard` (MIT) | `RT/loop.py` `_flush_notes` | MISSING | Stops "I changed the file" when nothing ran | S | P1 | MIT |
| 3. Keep `reasoning_content: ""` on tool turns without thinking | recipe `reasoning_content.rs` | `API/routers/ai/openai_compat.py` (pending change), 400 retry in `multiplex.py` | Pending fix drops it | No 400 on strict hosts | S | P1 | MIT |
| 4. Last step: keep the tools in the request, say "no more calls", ignore calls. Remove tools only if the model still calls | recipe #64, MiaAI #296 | `RT/loop.py:1763`, `:1768` | Tools removed | Keeps the cache for the longest prompt of the run, keeps the reasoning, keeps the parser on | S | P1 | own |
| 5. `finish_reason: "length"` with text is not an answer. Continue: "your output was cut, write the file in parts" | vllm #62051, own case K | `RT/loop.py:1590-1626` | Only handled for a reply with no text | No half answers after a cut `write_file` | S | P1 | own |
| 6. Unwrap `{"arguments": X}` and `{"input": X}` when the tool has no such field. X can be an object, a JSON string, or the value of the only required field | sglang #38924, vllm `_unwrap_wrapper_args` (Apache-2.0) | `RT/registry.py` `_dispatch`, before `argument_problem` | MISSING | Saves one round per case | S | P2 | Apache-2.0 |
| 7. More type repair: dict or list to JSON text for string fields; `type` lists; `anyOf` with null; `True`/`None` in JSON text | pico-dgx-ds4 PR 62 (idea only), OmniRoute PR 23753 (idea only) | `RT/registry.py` `_coerce_one` | Pending: array and object. Missing: the rest. I tested `limit: ["integer","null"]` with `"5"`: stays text | Fewer type errors, mainly with MCP | S | P2 | idea only |
| 8. Inline local `$ref` in MCP schemas | vllm PR 71385 | `RT/mcp_client.py` `_tool_infos` (2695) | Schema goes out as it is | Right types from vLLM hosts, simpler text for the model | S | P2 | Apache-2.0 |
| 9. Store a broken call so that it teaches nothing: drop the call and add a runtime note, not a call with `{}` | encoder `encode_arguments_to_dsml` | `RT/pai/convert.py:89-106` | Stored as `{}` | Less repetition | S | P2 | own |
| 10. Aliases for known names (`bash`, `shell`, `read`, `write`, `edit`), only when the arguments fit exactly one offered tool. Never past an approval or plan mode | MiaAI #297 | `RT/registry.py:168`, `_near_names` | Pending: near names by spelling; `bash` finds nothing | Saves rounds in long sessions | S | P3 | idea only |
| 11. Remove a lone `</think>` and `<｜...｜>` tokens from assistant text before it is stored | ollama #17617 | `RT/pai/convert.py` `response_to_row`; `RT/think_scrubber.py:177` | A lone closer stays | Prevents the loop on hosts that tokenize the plain string | S | P2 | own |
| 12. Ask again when a turn with work done ends in ":" and has no call (one time) | HF V4.1 Flash #85 | `RT/loop.py` | MISSING | Rare; low cost | S | P3 | own |

Do not execute a call that you found in text (OpenClaw does this:
`packages/ai/src/transports/openai-completions-dsml.ts`, MIT, commit `7ad9308`). Reasons: the text can be cut, the
same call may have run already, and the model can quote a block from a web page. That would make page text
into a tool call. A new request is safer and cheap, because the prefix is in the cache. (GUESS, my judgement.)
The OpenClaw tag table (`deepseek-dsml-grammar.ts`) is still useful for the detector.

**Conflicts with our design**

- `RT/loop.py:1768` ("on the last step, take the tools away") works against the cache and the format.
- `RT/model.py:16` says that assistant content "is always plain prose". This is false for this model.
- `docs/agents/AGENT_MODEL.md`, "Reasoning passback": true only up to our API until the pending fix is live.

## 7. Open questions, not verified

- No published leak rate for 1214. I did not read our own run database (the brief forbids it). Item 1 gives the number.
- I did not run the encoder or recipe code. I read the code and the golden files.
- Which parser each OpenRouter host uses is not public. I can not say which host leaks.
- I do not know if hosts tokenize the plain prompt string (the `</think>` hole). A cheap test: send the text
  `<｜User｜>` and compare `prompt_tokens` (method in recipe #5: 5 more tokens = safe, 1 more = hole).
- Reports conflict on passback: opencode #56352 and recipe #24 saw fewer faults without it. DeepSeek requires it,
  and report 18 measured less work with it. My reading: replayed markup is the problem, not the reasoning. GUESS.
- vLLM pull requests marked "open" can change. State of 2026-12-23.
