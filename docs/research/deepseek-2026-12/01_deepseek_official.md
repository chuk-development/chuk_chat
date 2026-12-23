# 01. DeepSeek: what the official sources say

Date of all reads: 2026-12-23. Our code: chuk_chat working tree, api_server `6b2f514` (this is also the deployed version).
Scope: api-docs.deepseek.com (English API reference, guides, integration pages, news from 2025-12 on, full change log),
model cards and prompt encoding on Hugging Face, the V4.1 technical report, and the `deepseek-ai` organisation on GitHub.
Marks: MEASURED, DOCUMENTED, REPORTED, GUESS (see the brief). "The docs" = `https://api-docs.deepseek.com`.
"0910" = the first V4.1 Flash (2026-09-10). "1017" and "1214" are its two updates.

## 1. Result

1. V4.1 Flash 1214 is the newest DeepSeek model. V4.1 Pro is named, but it has no date. We found no official word about V5.
2. Our reasoning passback does not reach the model. The runtime sends `reasoning_content`; our own API server removes it.
   DeepSeek says that a request with `tools` must send it back. This is the most important defect that we found.
3. The main gain of 1214 is parallel tool calls. Our prompt says "Do one step at a time" one line before
   "Call independent tools in the same round". These two rules conflict.
4. Effort on 1214: `high` is as good as `max` on DeepSWE. `max` is 10 points better on long terminal tasks.
5. The effort line is the first text of the prompt, and the tools come before the history. A change of effort or of `tools`
   in a session makes the full history a cache miss. A miss costs 50 times a hit at DeepSeek's own prices.
6. DeepSeek loads late tools in a system message at the end of the history. The text format is public. Hosts may accept it.
7. In DeepSeek's own test of 0910, a harness with one bash tool beat the same harness with 26 tools.
8. Server tools, native deferred tools, the documented 72 h cache and strict mode on `/beta` belong to DeepSeek's own API.

## 2. Findings

### 2.1 Models

| Claim | Mark | Source |
|---|---|---|
| `deepseek-flash` is served by DeepSeek-V4.1-Flash-1214. The call method and the price did not change. | DOCUMENTED | docs `/quick_start/pricing`, `/updates` (2026-12-14) |
| `deepseek-v4-pro` is still served, by DeepSeek-V4-Pro-0813, at its own price. The news of 2026-09-10 announced its end. The change log took this back. | DOCUMENTED | docs `/news/news260910`, `/updates` |
| The only official mention of V4.1 Pro: Pro requests go to Flash "until V4.1-Pro launches". No date. | DOCUMENTED | docs `/news/news260910` |
| V4.1 Pro was in a limited test in November (32 of 50 against 24 of 50 for V4 Pro on a private test). | REPORTED | https://news.aibase.com/flash/524708105777512234 (2026-12-07) |
| V5: only the string `deepseek-v5` in DeepSeek Harness tests. It is test data, not an announcement. | DOCUMENTED | `deepseek-harness` `e018ed8b99`, `packages/llm/llm-deepseek/tests/listed-catalog.spec.ts:67` |
| The Hugging Face organisation has nothing newer than 1214 (repo created 2026-12-12). MIT licence. | DOCUMENTED | https://huggingface.co/deepseek-ai |
| Vision is part of V4.1 Flash. The separate vision model is retired. V4 Pro has no image input. | DOCUMENTED | docs `/guides/vision`, `/quick_start/pricing` |
| Agent products: DeepSeek Harness (MIT, active), Computer Use in it, `dsh-superagent-prototype` (MIT, "research prototype"). | DOCUMENTED | https://github.com/deepseek-ai |

`api_server/model_info/retired_models.py` moves old V4 Pro ids to 1214. That is our own choice, not a DeepSeek retirement.

### 2.2 What changed from 1017 to 1214

DeepSeek says (DOCUMENTED, docs `/news/news261214`, `/updates`, model card of 1214):

- The model uses parallel tool calls. The output length stays about the same. The number of waits for tools goes down.
- Long computer use is much better. The Computer Use guide says that 1017 and V4 Pro "were not specifically trained" for it
  and are "not recommended".
- It builds full projects from fewer prompts.

| Benchmark (MEASURED by DeepSeek) | 1214 | 1017 |
|---|---|---|
| Terminal-Bench 4.1 | 61.1 | 39.2 |
| Terminal-Bench Science 0.1 | 46.5 | 11.3 |
| SWE-sweep | 13.1 | 4.9 |
| OSWorld V2.1 (offline subset, 82 tasks) | 83.3 | 74.9 |
| THU-ResearchMath (private) | 65.7 | 42.7 |

The coding-agent scores of 1214 come from the Claude Code harness. The news page does not give the version or the settings.
DeepSeek published no test of 1214 with parallel calls turned off.

The prompt format did not change. A diff of `encoding/encoding.py` from 1017 to 1214 shows one topic only: a special token
that occurs in user text or in a tool result is now encoded as plain text (`tokenize_prompt`). `config.json` is identical.
The Jinja template of 1214 also keeps images in tool results; the 1017 template turned them into text.
So a host that uses an old Jinja template can lose tool images. (DOCUMENTED; the effect on a host is a GUESS.)

### 2.3 Limits, sampling, thinking

| Topic | Value | Source (DOCUMENTED) |
|---|---|---|
| Context | 1,048,576 tokens, input plus output | docs `/api/list-models` |
| Maximum output | 393,216 tokens | same |
| Default `max_tokens` | 8K without thinking, 64K with thinking, 128K with effort `max` | docs `/api/create-chat-completion` |
| Recommended `max_tokens` | 256K or more | model card of 1214 |
| Harness default | `DEFAULT_MAX_TOKENS = 256_000` | `deepseek-harness` `packages/llm/llm-deepseek/src/defaults.ts:10` |
| Thinking switch | `thinking: {"type": "enabled" / "disabled"}`, on by default | docs `/guides/thinking_mode` |
| Effort | `reasoning_effort`: `none`, `low`, `high`, `max`. Default `high` | docs `/api/create-chat-completion` |
| Effort mapping | `minimal`→`low`; `medium` and `xhigh`→`high`; `ultra`→`max` | docs `/guides/thinking_mode` |
| `temperature` | No effect in thinking mode (fixed at 1.0). Works without thinking | docs `/guides/thinking_mode`, `/guides/anthropic_api` |
| `top_p` (Flash) | Thinking: 0.95 to 1.0. Without thinking: fixed at 1.0 | docs `/guides/thinking_mode` |
| Recommended sampling (1214) | `temperature` 1.0, `top_p` 1.0 (the 0910 card said 0.95 or 1.0) | model cards |
| `frequency_penalty`, `presence_penalty` | No longer supported, no effect | docs `/api/create-chat-completion` |
| `stop` | Up to 16 sequences of 512 bytes | same. Our route forwards only 4 |

**The effort is a number inside the prompt.** The model was trained with an effort from 1 to 100. `low` is 50, `high` is 75,
`max` is 100. The encoder writes this line as the first text of the conversation:
`Reasoning Effort: 75 (range 1-100, the higher the value, the more thorough the reasoning)`.
It appears only in thinking mode. (DOCUMENTED: `encoding/README.md` of 1214, technical report 5.1.4)

Results for effort:

- **1214** (MEASURED by DeepSeek; we read the values from the chart in `/news/news261214`, so they are approximate):

| Effort | DeepSWE v1.1 | Time per task | Terminal-Bench 4.1 | Time per task |
|---|---|---|---|---|
| low | 80.5 | 0.24 h | 47.5 | 0.66 h |
| high | 83.2 | 0.32 h | 51.3 | 0.84 h |
| max | 82.9 | 0.36 h | 61.1 | 0.97 h |
| 1017 at max | 80.5 | 0.79 h | 39.2 | 1.46 h |

- **0910** (MEASURED, report 5.3.2): the range 60 to 80 gives most of the accuracy of 100 for less than half of the tokens.
  The last step to 100 makes agent runs 1.6 to 1.8 times longer.

### 2.4 Price, cache, rate limits (first-party only)

Price of `deepseek-flash` per 1M tokens (DOCUMENTED, docs `/quick_start/pricing`):

| | Off-peak | Peak |
|---|---|---|
| Input, cache hit | $0.003 | $0.006 |
| Input, cache miss | $0.15 | $0.30 |
| Output | $0.60 | $1.20 |

Peak is 01:00-04:00 and 06:00-10:00 UTC, Monday to Friday, without Chinese public holidays. All other hours are off-peak.

Cache rules (DOCUMENTED, docs `/guides/kv_cache`):

- The cache is automatic. `cache_control`, `prompt_cache_key` and `prompt_cache_retention` have no effect.
- A hit needs a full match of a "cache prefix unit". Units are made at three places: at the end of the user input and at the
  end of the model output; at a common prefix that the system finds in several requests; at fixed token intervals.
- So the first request that shares only a part with an older one can miss. The third request can hit.
- "Cache construction takes seconds." A parallel request that starts at once can miss. (The second sentence is a GUESS.)
- Lifetime: "usually within a few hours to a few days". The report says more: the main cache of V4.1 has "a guaranteed
  lifetime of at least 72 hours" (report 3.2.1). This is about DeepSeek's own servers.
- `user_id` isolates the cache per user. Usage fields: `prompt_cache_hit_tokens`, `prompt_cache_miss_tokens`.

Rate limits (DOCUMENTED, docs `/quick_start/rate_limit`): 2500 concurrent requests for Flash and 500 for V4 Pro, per account.
Above the limit: HTTP 429. The server closes a request that has not started after 10 minutes. During the wait it sends
`: keep-alive` comments or empty lines. A larger limit is free on request.

### 2.5 What the prompt looks like, and what breaks the cache

Source: `encoding/encoding.py` of 1214, and `deepseek-recipe` commit `935817c` (MIT),
`deepseek-recipe-encoding/src/v4/dsv41.rs`. DOCUMENTED.

Order of the prompt: effort line, system prompt, `## Tools` block with all schemas, then the history.

| Change during a session | Effect on the first-party prompt |
|---|---|
| Add a row at the end | The prefix stays |
| Change the effort, or turn thinking on or off | The first text changes. Everything misses |
| Add, remove or reorder an entry of `tools` | The system prompt text stays. The full history misses |
| `tool_choice: "none"` | The `## Tools` block is not rendered. The history misses |
| Late tool through deferred loading | The schema is added at the end. The prefix stays |
| `role: "system"` message in the middle | It stays in place with its own `System` token. The prefix stays |

Tool results are sorted into the order of the calls. The order in which a client returns them does not matter.
A tool result and a user text directly after it become one user turn.

### 2.6 Tools

All rows are DOCUMENTED.

| Question | Answer | Source |
|---|---|---|
| Function format | OpenAI format. Name: `a-z A-Z 0-9 _ -`, at most 128 characters, unique | docs `/api/create-chat-completion` |
| Number of tools | We found no limit in the docs or in the `deepseek-recipe` checks. The only official advice is deferred loading for "a large tool catalog" | docs `/guides/tool_calls` |
| Parallel calls | "always enabled". `parallel_tool_calls` and `disable_parallel_tool_use` are ignored | docs `/guides/responses_api`, `/guides/anthropic_api` |
| `tool_choice` | `none`, `auto`, `required`, or a named function | docs `/api/create-chat-completion` |
| `tool_choice` with thinking | `required` and a named function return `400` in Chat Completions | same |
| Arguments | "the model does not always generate valid JSON, and may hallucinate parameters". Validate them | same |
| Error flag | `is_error` in a tool result is ignored. Write the error into the text | docs `/guides/anthropic_api` |
| Inserted calls | A client may insert a call and its result that the model did not make. The pair must be complete | docs `/guides/tool_calls` |
| Images | Allowed in `user`, `system` and `tool` messages. In `assistant`: `400` | docs `/guides/vision` |

**Reasoning passback.** The docs say: "for requests carrying the `tools` parameter, the `reasoning_content` must be fully passed
back to the API in all subsequent requests — even for turns where the model did not perform a tool call." If not: `400`.
(docs `/guides/thinking_mode`). The encoder keeps the thinking of all turns when tools are present, "because tool-calling
conversations require full context". A missing value becomes an empty thinking block. So a host that does not check the field
gives no error, but the model sees that it never thought before. (The last sentence is a GUESS from the code.)
DeepSeek's Anthropic endpoint can recover lost thinking through the call ids. The docs say: do not rely on it.

**Strict mode (Beta).** Needs `base_url="https://api.deepseek.com/beta"` and `strict: true` on every function.
It works with and without thinking. Supported schema (docs `/guides/tool_calls`):

- Types: `object`, `string`, `number`, `integer`, `boolean`, `array`, `enum`, `anyOf`, plus `$ref` and `$def` (also recursive).
- `object`: every property must be in `required`, and `additionalProperties` must be `false`.
- `string`: `pattern` and `format` (`email`, `hostname`, `ipv4`, `ipv6`, `uuid`). Not `minLength`, `maxLength`.
- Numbers: `const`, `default`, `minimum`, `maximum`, `exclusiveMinimum`, `exclusiveMaximum`, `multipleOf`.
- `array`: not `minItems`, `maxItems`.

**Deferred tools.** Only `deepseek-flash`, only two of the three API formats:

- Anthropic format: `defer_loading: true` in `tools`. Load with a `tool_reference` block in a `tool_result`, or with a
  `tool_addition` block in a mid-conversation `system` message. Loading only adds. `tool_removal` is not supported.
- Responses format: a `tool_search` tool with `execution: "client"`. The answer is a `tool_search_output` with full schemas.
- Chat Completions: "has no deferred loading".
- No beta header is necessary. `anthropic-beta` is ignored for `/messages`, except `files-api-2025-04-14` for file images.

The recipe shows what the model reads when a tool is loaded late. It is a system message at that point of the history with:

```text
### Updated Tool Schemas

{one JSON schema per line}
```

A client can send the same text as a normal `role: "system"` message in Chat Completions. GUESS: the model then reads almost
the same prompt as on the first-party route. Not tested: whether a host accepts a call to a name that is not in `tools`.

**System messages in the middle.** Flash is `system_prompt_update: "in-history"`: a later system message wins over an earlier one
when they conflict. V4 Pro is `leading-only`. (docs `/api/list-models`)

**Date and place.** A message with `role: "latest_reminder"` before the user message, in the form
`2026-11-10,Tuesday,Singapore,Web,English`. It has no time of day. (docs `/guides/latest_reminder`)

### 2.7 Endpoints and server-side tools

- Chat Completions `https://api.deepseek.com`, Anthropic format `/anthropic`, Responses `/responses`. All are stateless.
- Server tools `deepseek_web_search` and `deepseek_read_url` work in all three. With thinking, a search does up to about 20
  steps. They cannot be combined with deferred tools or other server tools. DeepSeek says that they are "designed for conversations".
  For agents it recommends the Search and Fetch APIs instead. (docs `/guides/web_tools`)
- Search and Fetch: `POST /v1/tools/search` and `/v1/tools/fetch`, $0.75 per 1,000 successful calls, 100 and 25 requests per second.
  A search result has a `summary` of 600 to 800 characters for the model, and a score from 0 to 3 (1.5 or more is good).
- Also: Files, OCR, speech to text, text to speech, conversation title, content check. (docs `/updates`, 2026-11-13)
- JSON mode can return only spaces when the output is not JSON. Handle a blank answer. (docs `/guides/json_mode`)

### 2.8 Images

- Up to 1024 tokens per image. DeepSeek scales a larger image down to about 1300 x 1300 pixels in total (1.69 megapixels).
  A 1440 x 900 screenshot keeps its size. A 1920 x 1080 screenshot loses detail. (DOCUMENTED; the examples are our arithmetic)
- `detail: "low"` scales to 512 x 512. All other values keep the original.
- JPEG, PNG, GIF, WebP. 600 images per request. 8192 pixels per side, but only 4096 with 15 or more images.
  (docs `/guides/vision`)

### 2.9 What DeepSeek recommends for agents

There is no general prompt guide for agents in the docs. The advice is in settings and test setups.

**Settings for named harnesses** (DOCUMENTED, docs `/quick_start/agent_integrations/...`):

| Harness | Settings that matter |
|---|---|
| Claude Code | Effort `max`; `CLAUDE_CODE_AUTO_COMPACT_WINDOW=786432`; Flash also for subagents |
| Codex, `deepseek-flash` | `tool_mode: "code_mode_only"`, default effort `high`, parallel calls on, tool output cut at 10,000 tokens, 95 % of the window usable |
| Codex, `deepseek-v4-pro` | `tool_mode: null`, all else about the same |
| OpenCode | Version 1.18.30 or newer |
| WorkBuddy, CodeBuddy | 128,000 input and 8,192 output tokens (a cautious example) |
| Hermes, OpenClaw, Reasonix | Old pages: they still name V4 models. No tuning advice |
| Oh My Pi (`awesome-deepseek-agent` `9546b8f`) | Warns that passback at third-party hosts "varies". Written for V4 |

The Codex base prompt that DeepSeek ships for Flash is an OpenAI prompt ("You are Codex, an agent based on GPT-6"), with
no visible DeepSeek rule. It asks to run independent reads in one step and to finish the work without needless questions.

**Computer Use guide:** "We recommend using PTC mode" (the model writes a program that calls tools), and turn off animations.

**Published test setups** (DOCUMENTED, technical report 5.3 and B.1; model 0910):

- `temperature` 1.0, `top_p` 0.95, effort 100, 1M context, at most 500 model rounds.
- "We add no experimental system prompt."
- DSH Minimal: one bash tool. mini-SWE: one bash tool, one tool call required in each turn, a marker to finish.
- DSH Standard: 26 tools. DSH PTC: `run_code` in TypeScript over 24 tools.

| Harness (0910, effort max, MEASURED by DeepSeek, report table 4) | DeepSWE v1.1 | Terminal-Bench 2.1 |
|---|---|---|
| mini-SWE | 74.2 | 90.3 |
| DSH Minimal | 72.6 | 90.6 |
| DSH Standard | 70.5 | 85.8 |
| Claude Code 2.1.251 | 69.8 | 88.0 |
| DSH PTC | 67.6 | 85.8 |
| Pi | 66.2 | 86.1 |
| Codex | 65.6 | 84.1 |
| OpenCode | 65.5 | 85.0 |

Read this with care. The tests are coding tasks. The model is 0910, not 1214. The report says that harness choice matters
"at least as much as the effort tier" on Terminal-Bench 2.1.

**What the model was trained in** (DOCUMENTED, report 5.1): Claude Code in several versions, OpenCode, Pi, and DSH in all three
modes. For general agents DeepSeek built many mocked tools that copy "SaaS and enterprise applications".
GUESS: tools that look like those of Claude Code or of a known public API are closer to the training data than own designs.

**More than one agent** (MEASURED, report 5.3.5, 0910, "preliminary"): a lead with named, persistent teammates, a mailbox and a
task board beat one agent at every time limit. ProgramBench at 8 h: 30.0 against 20.4. FrontierSWE v2 at 20 h: 32.9 against 28.2.
At 1 h the gain was small (13.6 against 12.8). The report does not compare the cost.

**Known risk** (DOCUMENTED, report 6): the new sparse attention can lose quality in untested edge cases. DeepSeek names
"sparse retrieval over long contexts" and the point where a cached session continues.

### 2.10 First-party only, or part of the weights

Part A is only on DeepSeek's own service or endpoints. Report 03 checks what each host really does.

| A: first-party only | B: the open weights know it, a host can offer it |
|---|---|
| `/beta` endpoint for strict mode and prefix completion | Thinking and the effort number from 1 to 100 |
| `deepseek_web_search`, `deepseek_read_url`, Search, Fetch | Mid-conversation system messages |
| Files, OCR, speech, `title`, `safety_check` | Late tools in a system message |
| Recovery of lost thinking through call ids | Images, also in tool results |
| Off-peak price, $0.003 cache price, 72 h cache, `user_id` | `latest_reminder` |
| Mapping of `claude-*` model names | Tool namespaces (`search::lookup`) |

A host can build its own strict mode, its own cache and its own Anthropic endpoint. The values above are then not valid for it.
The numeric effort is not in DeepSeek's own API. That API accepts only the named levels.

## 3. What to copy

`RT` = `agents/runtime/src/chuk_agents_runtime`. API = the api_server repository. "Effect" is our estimate (GUESS) if no number is given.

| # | Idea | Source | Our file | Our status (checked) | Expected effect on DeepSeek | Effort | Prio | Licence |
|---|---|---|---|---|---|---|---|---|
| 1 | Forward `reasoning_content` of assistant rows to the host | docs `/guides/thinking_mode` | API `routers/ai/openai_compat.py`, `openai_messages_to_upstream`; `routers/ai/multiplex.py` | BROKEN. The runtime sends it (`RT/pai/model.py:163`). The server drops it; `tests/test_openai_compat.py` (`test_messages_are_translated_to_the_socket_shapes`) even requires this | The model keeps its plan between tool rounds. Fewer repeated steps | M (each host needs a test) | P1 | docs, fact only |
| 2 | Remove "Do one step at a time. Read the tool result before the next step." Say: wait only when a call needs an earlier result | docs `/news/news261214` | `RT/prompt.py:48` | CONFLICT with the next rule in the same file. `_ROUNDS_ANCHOR` (line 344) upgrades old stored prompts: keep it, and add a step that removes the line from them | More parallel calls, shorter runs. This is the main gain of 1214 | S | P1 | fact only |
| 3 | Name 1214 in the code defaults | docs `/updates` | `RT/backend.py:72`, `TOOL_CALL_CAPABLE_MODELS`, `DEFAULT_AUX_MODEL`; `schema.py` (`default`, `aux`) | All still say 1017. We did not read the live host settings | Better scores in all DeepSeek tests | S | P1 | fact only |
| 4 | Send an explicit effort: `high` by default, `max` for long hard tasks | chart in `/news/news261214` | `schema.py` (`reasoning_effort` is empty); `RT/data/modes/careful.json` (`high`) | Empty means the default of the host | Same quality on each host. `max`: +10 points on Terminal-Bench 4.1 for about 16 % more time | S | P1 | fact only |
| 5 | Keep the effort fixed inside a session. Apply a change at a compaction or a new task after a long pause | `encoding.py` (`render_reasoning_effort`) | `RT/run_modes.py`, `executor.py` (`mode.reasoning_effort`) | A mode sets its own effort (`quick` = low) | Avoids a full cache miss at each switch | S-M | P2 | MIT |
| 6 | Load late tools with a system message `### Updated Tool Schemas`, and keep `tools` unchanged | `deepseek-recipe` `dsv41.rs`, `render_message` | `RT/tool_search.py`, `RT/pai/tools.py`, `RT/pai/convert.py` | A found tool joins `tools` (one full miss for each discovery, `docs/PYDANTIC_AI_LOOP.md` section 14) | The history stays cached. Test first with the hosts we use | M | P2 | MIT |
| 7 | Raise the output limit from 32,768 to 65,536, and to 131,072 for `max` | docs `/api/create-chat-completion`; card says 256K or more | `RT/backend.py:76`, `request_max_tokens` | 32,768. The cap prevents `402` answers from OpenRouter | Fewer cut answers and cut tool arguments. Watch for new `402` errors | S | P2 | fact only |
| 8 | Let read-only shell commands run in parallel | docs `/news/news261214` | `RT/registry.py:144` `CONCURRENCY_SAFE_TOOLS` | 13 read tools run in parallel (limit 10). `run_command` does not. Browser tools never do, on purpose: they share one page (`RT/mcp_client.py`, `concurrency_safe`) | 1214 sends more calls per round. Our loop runs a part of them one by one | M | P2 | fact only |
| 9 | Test a small tool set (shell, files, script) against the full set on our own tasks | report table 4 | `RT/tool_search.py` `CORE_TOOLS` | About 16 core tools are always visible | Up to 5 points in DeepSeek's coding test of 0910. Unknown for our tasks | M | P2 | fact only |
| 10 | Make the summary call a continuation of the same request on the same model | docs `/guides/kv_cache` | `RT/context.py:435` `AuxSummarizer` | The old rows go as new text to the aux model without thinking. This is always a miss | A cached read costs 1/50 at first-party prices. Needs a sticky host | M | P3 | fact only |
| 11 | Keep browser screenshots below 1.69 megapixels | docs `/guides/vision` | `RT/browser.py` | Not checked: the real size at run time | Small text stays readable and coordinates stay exact | S | P3 | fact only |
| 12 | Use the `deepseek-recipe` renderer as a test tool: render our requests and compare the prefixes | `deepseek-recipe` | `agents/runtime/tests/test_prompt_cache_prefix.py` | The test compares JSON, not the real prompt | Finds breaks that JSON does not show, for example the effort line | S-M | P3 | MIT |

Not worth it now:

- **Strict mode:** it needs the first-party beta endpoint. Our route drops `strict` (API `docs/openai_chat_completions.md`). Our
  own argument check stays necessary.
- **`latest_reminder`:** it has no time of day, and hosts may refuse the role. Our clock row has more information.
- **Server tools:** DeepSeek itself recommends the Search and Fetch APIs for agents. We have our own search and fetch tools.
- **Script tool only (PTC):** we have it already (`RT/codemode.py`). DeepSeek selects it for Codex and recommends it for
  Computer Use. Its own coding test of 0910 ranks it below plain bash. Keep it as an additional tool.

Correction for our docs: idea 105 ("programmatic tool calling, OPEN") in `docs/research/DEEPSEEK_HARNESS_IDEAS.md` is done as
`run_tool_script` in `RT/codemode.py`. The section "Reasoning passback" in `docs/agents/AGENT_MODEL.md` describes only the
runtime half. The header of `RT/skills.py` says that the backend folds system messages into one. On the
`/v1/chat/completions` route this is no longer true: `openai_messages_to_upstream` keeps them in place.

## 4. Open questions

1. Which hosts accept `reasoning_content` in the history, and under which field name? Which ones ignore it silently? (Report 03)
2. Does a host accept a call to a tool that is only in a system message (idea 6)? We made no live request.
3. Does a host move or merge system messages that are in the middle of the history?
4. What does a host use when no effort is sent? DeepSeek's default is `high`, but this is a rule of its server, not of the weights.
5. The effort values of 1214 come from a chart. DeepSeek gives no table and no number of runs for them.
6. The harness table and the token numbers for effort are for 0910. No official source repeats them for 1214 or for tasks
   with mail, calendar and browser.
7. Whether item 1 causes real failures in our runs. We did not read run traces, because they contain private data.
8. We did not read the news pages before 2025-12 in full, only their change log entries. We compared the Chinese pages only in part.
9. The setup of the 1214 tests (Claude Code version, effort, `top_p`) is not published.

Local copies of all pages, cards and the report text: `_scratch/deepseek-research/01/` (not in git).
