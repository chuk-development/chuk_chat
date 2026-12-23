# 03 Hosts for DeepSeek V4.1 Flash 1214

Date of all live data: 2026-12-23, unless a line says otherwise.
Code read: `chuk_chat` 1b4530c0e, `api_server` 6b2f514 (the live API reports the same `git_sha`).
Marks: MEASURED, DOCUMENTED, REPORTED, GUESS (see the shared brief).

## 1. Result

1. **Our server drops `reasoning_content`.** The runtime sends it, the API route deletes it. No host gets it. This cancels the CHAT-181 work.
2. **`profile:standard` does not work for Agents.** Our runtime replaces it with the host that has the lowest output price. Today that is `primalabs/mxfp4`.
3. That host costs **$0.046** for a 40-step run. Its cached input costs 4 to 30 times more than on the recommended hosts. Our pickers do not look at the cache price.
4. Prefix cache: one run normally stays on one host, because the runtime pins one slug. No session key goes to the host.
5. Tool-call errors differ by host: median 0.02 % to 1.8 % per request on the ZDR hosts.
6. Recommended order: `sail-research/fp4/us`, `particle-ai/us`, `fireworks`, then Fireworks direct. Estimate: **$0.018** for a 40-step run at 60k context.
7. For EU only: `inceptron/fp4`. It is the only EU host for 1214 on OpenRouter ($0.033 for the same run).
8. Do not pin `fireworks/spot`, `/flex` or `/ultrafast` now. A bug sends them to the standard endpoint and bills the wrong price.
9. `morph/fp8` is in our live Standard chain. Morph's own policy keeps content for up to 30 days on non-enterprise tiers.

## 2. How we pick a host today

### 2.1 The path of one agent request

| Step | What happens | Where |
|---|---|---|
| 1 | The host reads `/v1/models_info` when an account connects. The runs use this list. | `agents/host/src/chuk_agents_host/host.py:1980` |
| 2 | `resolve_model` takes the named host if the catalogue lists it. Else it takes the lowest **output** price. | `agents/runtime/src/chuk_agents_runtime/backend.py:397`, `:478` |
| 3 | The runtime sends that slug as `provider` in each request of the run. | `pai/model.py` `chuk_model_settings` |
| 4 | The API pins it: `order: [slug]`, `allow_fallbacks: false`, `zdr: true`, and `require_parameters: true` with tools. | `api_server/routers/ai/multiplex.py:2854`, `:3036`; `chat/upstream.py:57` |
| 5 | Without a slug, the API takes the lowest sum of input and output price. | `api_server/model_info/service.py:516`, `:592` |

All steps are DOCUMENTED (code).

### 2.2 Finding A: `reasoning_content` is deleted (DOCUMENTED, code and test)

- The runtime sends the thinking of earlier turns (`pai/model.py:184`, CHAT-181).
- `openai_messages_to_upstream` builds new assistant messages with `role`, `content` and `tool_calls` only. Its docstring says that `reasoning_content` is dropped (`api_server/routers/ai/openai_compat.py:343`).
- The test `test_messages_are_translated_to_the_socket_shapes` in `tests/test_openai_compat.py` asserts this result.
- This applies to OpenRouter and to direct hosts, because both use the same message list.
- DeepSeek says: when a request has `tools`, "the `reasoning_content` of all previous turns should be passed back". DOCUMENTED: https://api-docs.deepseek.com/guides/thinking_mode
- OpenRouter accepts `reasoning_content` as an alias of `reasoning`. DOCUMENTED: https://openrouter.ai/docs/guides/best-practices/reasoning-tokens
- Artificial Analysis passes it back in its reference setup for V4.1 Flash 1017. DOCUMENTED: https://artificialanalysis.ai/methodology/endpoint-accuracy-index
- `docs/agents/AGENT_MODEL.md` ("Reasoning passback") says that this works. It is only true up to our own API.
- The app socket has a related gap: it replays only signed or encrypted blocks (`api_server/chat/reasoning_details.py`, docstring).
- Not measured: how much quality we lose with 1214.

### 2.3 Finding B: Standard is lost in Agents (MEASURED, offline run of our code)

I ran the real `resolve_model` on the live catalogue. Script: `_scratch/deepseek-research/03/resolve_check.py`.

| Input | Result |
|---|---|
| 1214, no host | `primalabs/mxfp4` |
| 1214, `profile:standard` | `primalabs/mxfp4` |
| 1214, `deepinfra/fp8` | `deepinfra/fp8` |
| 1017, no host | `deepinfra/fp8/flex` |

- The API can read `profile:standard` (`openai_compat.py`, CHAT-129). The runtime never sends it, because the marker is not a host in the catalogue.
- `primalabs/mxfp4` had 88.3 % uptime on 2026-12-21, and 100 % on the two days after.
- `deepinfra/fp8/flex` (1017) had a p95 first-token time of 9.6 s.
- The config default of the runtime is still 1017, not 1214 (`chuk_agents_config/schema.py:504`). A run uses 1214 only when the task or the agent names it.

### 2.4 Finding C: the price rule is wrong for agents (MEASURED)

An agent run has about 95 % cached input. The cache price then decides the cost. Both pickers ignore it.

| Host | Input / cached / output, $ per 1M | 40-step run |
|---|---|---|
| `primalabs/mxfp4` (our pick) | 0.020 / 0.018 / 0.10 | $0.0458 |
| `sail-research/fp4/us` | 0.090 / 0.0006 / 0.24 | $0.0179 |

`model_info/profiles.py` already has the right formula (`turn_cost_usd`, 85 % cache). Only the profile fallback uses it.

### 2.5 Finding D: stickiness

- A run keeps one host as long as that host answers. This is good for the cache.
- `/v1/chat/completions` passes no `request_meta`. So `_chat_session_key` is empty and no `session_id` goes out (`multiplex.py:2960`).
- Fireworks direct gets a key per **user**, not per conversation (`multiplex.py:2995`). Fireworks asks for one ID per conversation. DOCUMENTED: https://docs.fireworks.ai/guides/prompt-caching
- OpenRouter does not use sticky routing when a request sets `provider.order`. We always set it, except after an unpin or a direct-host failure. DOCUMENTED: https://openrouter.ai/docs/guides/best-practices/prompt-caching
- So a `session_id` alone does not repair a host change on our pinned requests. The server must remember the host.
- After a host change inside one request, the server does not store the new host for the run. The next request starts with the old pin again. Only a 180 s cooldown in the memory of that server process moves it away.

### 2.6 Finding E: what happens on failure

Server, for a pinned OpenRouter host (`multiplex.py:3103` to `:3320`):

1. On 429, 5xx, 404 or a lost connection: try a host that is not dearer in any price part.
2. Then try the lowest input + output price of the rest.
3. Then remove the pin. OpenRouter picks from the ZDR hosts, without the failed ones and without `fireworks`.
4. If OpenRouter refuses our account (401, 402, 403): use Fireworks direct.

Runtime (`model_fallback.py`): two failed retries, then the next model: 1017, then `mistralai/mistral-small-2603`.

Problems:

- `mistralai/mistral-small-2603` is not in the live catalogue (33 models) and has no entry in `retired_models.py`. The last fallback is dead. MEASURED.
- A host that leaves the catalogue gives HTTP 400 `invalid_provider` (`openai_compat.py:829`). The runtime does not retry a 400 and does not fall back. The host's list can be old, so a run can stop for this reason. DOCUMENTED (code), not seen live.
- This is a real case: `relace/fp4` heads our Standard chain since 2026-12-15 and is gone now. The server skips it for Standard, so the live chain is `deepinfra/fp8`, `morph/fp8`. MEASURED: https://api.chuk.chat/v1/profiles

### 2.7 Finding F: Fireworks tier slugs go to the wrong endpoint (MEASURED, offline run of our code)

- `_is_fireworks_provider` accepts each slug that starts with `fireworks/` (`api_server/chat/upstream.py:34`).
- With a pin on `fireworks/spot`, `/us/spot`, `/flex`, `/spot/flex` or `/ultrafast`, the function returns the direct standard endpoint. Script: `_scratch/deepseek-research/03/fw_direct_check.py`.
- Billing uses the price of the pinned entry (`_bill_usage`). For `fireworks/spot` the user pays $0.075 / $0.30. The standard price is $0.15 / $0.60. We pay the difference.
- With `fireworks/ultrafast` the user pays 2.5 times the standard price and gets standard speed.

### 2.8 Reasoning effort and other parameters

- The effort goes through: as `reasoning: {effort}` to OpenRouter and as `reasoning_effort` to direct hosts. All 67 listed endpoints accept it. DOCUMENTED.
- The runtime first limits the level to `none, low, high, max` from the catalogue (`clamp_reasoning_effort`).
- With no level set, OpenRouter gets `enabled: true` and a direct host gets no field. DeepSeek's default is `high`.
- All 67 endpoints accept `tools`, `tool_choice`, `max_tokens` and `reasoning`. So `require_parameters` removes no host today.
- Only 19 of 67 list `parallel_tool_calls`. The runtime does not send it. If we send it, `require_parameters` removes 48 endpoints, also Sail and Fireworks.
- Only 6 of 67 list `strict_tool_schemas`: `fireworks`, `morph/fp8`, `morph/fast`, `particle-ai/us`, `particle-ai/us/fast`, `pearl-research/fp4`. We send `strict: false`.

## 3. The hosts

### 3.1 Sources and limits

- Prices, limits, parameters: https://openrouter.ai/api/v1/models/deepseek/deepseek-v4.1-flash-1214/endpoints (67 endpoints; 61 for 1017).
- Speed and first-token time: https://api.chuk.chat/v1/models_info (30-minute p50 from OpenRouter).
- Tool-call errors and cache hits: the public data behind the OpenRouter model page (`/api/frontend/v1/stats/...`). It is not a documented API and can change.
- Tool-call error rate = requests with an invalid call / requests that end with `tool_calls`. Invalid means bad JSON, unknown or missing name, or a schema mismatch. DOCUMENTED: https://openrouter.ai/docs/guides/routing/auto-exacto
- This metric does **not** count a tool call that leaks as text.
- Each host has different customers. So a difference is a signal, not a clean test. I use the median of the days 12-16 to 12-23, because single days have peaks.

### 3.2 Candidates for 1214 (MEASURED)

"Own ZDR" = the host's own public policy, not OpenRouter's label. OpenRouter labels each host in this table as ZDR, except `deepseek`.

| Host | Quant. | $ in / cached / out | Max out | tok/s | First token | Tool errors, median (max day) | Cache hit | Run | Own ZDR |
|---|---|---|---|---|---|---|---|---|---|
| `sail-research/fp4/us` | fp4 | 0.090 / 0.0006 / 0.24 | 384k | 171 | 812 ms | 0.055 % (0.12) | 95.3 % | $0.018 | yes |
| `particle-ai/us` | fp8 | 0.0575 / 0.0049 / 0.45 | 944k | 194 | 339 ms | 0.05 % (0.19) | 95.8 % | $0.029 | yes |
| `fireworks` | ? | 0.150 / 0.003 / 0.60 | 944k | 176 | 744 ms | 0.03 % (0.06) | 95.8 % | $0.039 | yes |
| `fireworks/spot` | ? | 0.075 / 0.0015 / 0.30 | 944k | 193 | 672 ms | 0.055 % (0.11) | 94.9 % | $0.020 | yes |
| `inference-net/fp8/us` | fp8 | 0.140 / 0.006 / 0.22 | 944k | 182 | 412 ms | 0.02 % (0.04) | 95.9 % | $0.036 | unclear |
| `doubleword/fp8` | fp8 | 0.070 / 0.0049 / 0.32 | 944k | 148 | 919 ms | 0.03 % (0.06) | 93.7 % | $0.027 | not checked |
| `morph/fp8` | fp8 | 0.047 / 0.002 / 0.181 | 944k | 192 | 476 ms | 0.115 % (0.50) | 95.7 % | $0.015 | **no** |
| `relace/prime` | ? | 0.020 / 0.014 / 0.10 | 944k | 172 | 425 ms | 0.135 % (0.26) | 90.5 % | $0.037 | not found |
| `primalabs/mxfp4` | mxfp4 | 0.020 / 0.018 / 0.10 | 944k | 121 | 684 ms | 0.03 % (0.80) | 88.6 % | $0.046 | not checked |
| `deepinfra/fp8` | fp8 | 0.098 / 0.0029 / 0.294 | 393k | 110 | 640 ms | 0.305 % (6.41) | 94.9 % | $0.026 | yes |
| `inceptron/fp4` (EU) | fp4 | 0.120 / 0.003 / 0.50 | 944k | 138 | 444 ms | 0.28 % (0.40) | 95.8 % | $0.033 | yes (our earlier note) |
| `modelrun/fp4` | fp4 | 0.035 / 0.001 / 0.22 | 131k | 97 | 1044 ms | 0.66 % (0.90) | 92.5 % | $0.012 | not checked |
| `cloudflare` | ? | 0.075 / 0.0001 / 0.30 | 944k | 104 | 1294 ms | 1.0 % (1.81) | 93.3 % | $0.016 | not checked |
| `deepseek` (official) | ? | 0.150 / 0.003 / 0.60, double at peak | 393k | 187 (7-day) | - | 7.7 % (41.6) | 98.1 % | $0.039 | **no** |

- Context is 1,048,576 tokens on all of these.
- "Run" uses a fixed 95 % cache hit rate, so that only the price differs. See section 4.
- Uptime 12-21 to 12-23: 100 % for Particle, Morph, Fireworks spot and inference.net. Sail US: 99.65 %, 99.92 %, 100 %. Inceptron: 99.9 % or better.
- The full table of all 67 + 61 endpoints is in `_scratch/deepseek-research/03/join.txt` (local only).

### 3.3 Hosts with weak tool calls

- ZDR hosts with a median of 1 % or more: `featherless/fp8` 1.8 %, `crusoe/fp8` 1.3 %, `modal/fast` 1.1 %, `baseten/fast` 1.1 %, `venice/fp8` 1.1 %, `cloudflare` 1.0 %. MEASURED.
- Other ZDR hosts with one bad day above 5 %: `deepinfra/fp8` 6.4 %, `pareto-inference/fp8` 6.4 % (both on 12-17), `primeintellect` 6.2 %, `modal` 6.1 %. MEASURED.
- The official DeepSeek endpoint fell from 41.6 % on 12-16 to 0.4 % on 12-23. GUESS: one large client with bad schemas. It shows how much the customer mix changes this number.
- 1017 for comparison: `fireworks/spot/flex` 0.01 %, `particle-ai/fp8` 0.035 %, `sail-research/fp4/us` 0.045 %, `deepinfra/fp8` 0.47 %, `nebius/fp4` 1.5 %, `modal/fast` 8.0 %. MEASURED.
- Chance of at least one invalid call in 40 steps, if the errors are independent: 2 % at 0.055 %, 11 % at 0.3 %.

### 3.4 Independent accuracy test

- Artificial Analysis tested 1017 with BFCL (tool calls), HLE and a long-context test, against a reference that it hosts itself.
- 28 scored endpoints are within the range of the reference, from 98.2 % to 102.1 %. Fireworks 100.8 %, DeepInfra 101.7 %, PrimaLabs 100.3 %. MEASURED, runs from 2026-10-28 to 2026-11-27: https://artificialanalysis.ai/models/deepseek-v4-1-flash-1017/providers
- Scaleway is below the range (82.7 %). Its BFCL score is normal (0.452). Its HLE score is low (0.334, others about 0.70).
- There are no accuracy scores for 1214 yet. Sail, Particle, Morph and Inceptron are not in the 1017 list.
- So the wrong template or a bad day matters more than the `fp4` or `fp8` label. The official weights are already MXFP4 plus FP8 (`api_server/docs/PROVIDER_PICK.md`).

### 3.5 Tool calls that leak as text

- vLLM issue 73872 (open, 2026-12-12), model V4.1 Flash: 5 of 29,606 agent responses put raw DSML tags into `content`. In most cases the response had `finish_reason: stop` and no tool call. The agent then stops silently, or one parallel call is lost. MEASURED by the reporter: https://github.com/vllm-project/vllm/issues/73872
- Four of the five cases had a context of 90k tokens or more. At this rate, 40 steps have a 0.7 % chance.
- SGLang fixed a related fault on 2026-09-22. Its text reports that the fault hit 4 to 6 % of V4 requests with tools. REPORTED: https://github.com/sgl-project/sglang/pull/39632
- Related vLLM items that are still open: 58640, 61142, 68692.
- OpenRouter does not say which engine a host runs. So we must detect the leak ourselves.
- We have no such check. A search for `dsml` in `agents/runtime/src`, `agents/executor/src`, `api_server/routers` and `api_server/chat` finds nothing.

### 3.6 Which hosts lose the reasoning?

- I found no published list for V4.1 Flash. This is an open gap.
- Fireworks reported broken reasoning traces at several hosts in the first days of V4 Pro (2026-04-27). It names no host. It advises a test that sends the reasoning back across tool calls. REPORTED: https://fireworks.ai/blog/deepseek-v4-pro-production-validation
- We cannot see such a fault today, because our own server removes the field first.

### 3.7 Data policy

| Host | Own statement | Source |
|---|---|---|
| Fireworks | No prompt or output storage for open models. Cache in volatile memory for minutes. | https://docs.fireworks.ai/guides/security_compliance/data_handling |
| Sail | ZDR by default for inference. No training without consent. | https://docs.sailresearch.com/security |
| Particle AI | ZDR by default for synchronous inference. | https://particle.ai/privacy |
| DeepInfra | No content logs, no training on open models. | https://docs.deepinfra.com/account/data-privacy |
| inference.net | No training. Uses data also "to debug issues". No clear ZDR text found. | https://inference.net/privacy-policy |
| Morph | "Paid tiers are not ZDR." Deletes within 30 days. ZDR only with a signed enterprise addendum. | https://www.morphllm.com/privacy |

- OpenRouter still labels Morph as ZDR. OpenRouter says that it has special agreements with some hosts. I cannot see if Morph is one of them. DOCUMENTED: https://openrouter.ai/docs/guides/features/zdr
- `zdr: true` can also allow "Safety Retention" endpoints. This depends on our account setting (same page). I could not check the setting.
- OpenRouter's EU routing lists only Inceptron for 1214. It needs a Business plan. DOCUMENTED: model page, "EU in-region routing".
- For 1017 there are more EU companies: Nebius and Mistral (both 0.30 / 1.20). Company country is not the same as data location.
- The official DeepSeek API is not ZDR, so our filter already removes it.

### 3.8 Cache lifetime

- Fireworks: "at least several minutes", up to several hours. Separate cache per account. DOCUMENTED.
- DeepSeek (official): a cached unit ends at the end of the user input and at the end of the model output. A request must match the full unit. DOCUMENTED: https://api-docs.deepseek.com/guides/kv_cache
- GUESS: with this rule, missing reasoning also prevents a match on the "end of model output" unit. The effect is small, because the older prefix still matches.
- Sail, Particle, Morph, Inceptron: I found no published lifetime.
- All traffic of 1214 on OpenRouter has a 95.2 % cache hit rate. MEASURED.

### 3.9 Spot and flex

- Fireworks Spot: "Under heavy load your requests can return 429s." It is made for work that can retry. DOCUMENTED: https://fireworks.ai/pricing
- Fireworks Flex: slower, but not preempted. "Built for background agents." Cached input is free on 1214. Same source.
- `fireworks/flex` costs $0.023 per run. It is interesting for automations, after the fix of finding F.

## 4. Cost of a 40-step run

Assumptions:

- 40 model calls. Each call has 60,000 input tokens. Total input = 2,400,000 tokens.
- 95 % of the input comes from the cache. This is the measured average (95.2 %).
- 600 output tokens per step, with reasoning. Total 24,000. This number is my assumption.

Calculation for `sail-research/fp4/us`:

```
new input     2,400,000 x 5 %  =   120,000 x $0.0900 / 1M = $0.0108
cached input  2,400,000 x 95 % = 2,280,000 x $0.0006 / 1M = $0.0014
output        40 x 600         =    24,000 x $0.2400 / 1M = $0.0058
total                                                       $0.0179
```

The same for our pick of today, `primalabs/mxfp4`:

```
new input       120,000 x $0.020 / 1M = $0.0024
cached input  2,280,000 x $0.018 / 1M = $0.0410
output           24,000 x $0.100 / 1M = $0.0024
total                                   $0.0458
```

What changes the result:

| Host | 95 % cache | 90 % cache | No cache | One cold change to this host | 3x output | Context grows 20k to 60k |
|---|---|---|---|---|---|---|
| `sail-research/fp4/us` | $0.0179 | $0.0287 | $0.222 | +$0.0054 | $0.0294 | $0.0121 |
| `particle-ai/us` | $0.0289 | $0.0352 | $0.149 | +$0.0032 | $0.0505 | $0.0218 |
| `fireworks` | $0.0392 | $0.0569 | $0.374 | +$0.0088 | $0.0680 | $0.0280 |
| `inceptron/fp4` | $0.0332 | $0.0473 | $0.300 | +$0.0070 | $0.0572 | $0.0238 |
| `deepinfra/fp8` | $0.0255 | $0.0369 | $0.242 | +$0.0057 | $0.0396 | $0.0175 |
| `morph/fp8` | $0.0145 | $0.0199 | $0.117 | +$0.0027 | $0.0232 | $0.0102 |
| `primalabs/mxfp4` | $0.0458 | $0.0461 | $0.050 | +$0.0001 | $0.0506 | $0.0313 |

- Loss of the cache costs 5 to 12 times more on the good hosts. So stickiness is worth more than a cheaper list price.
- One host change costs about half a cent. Do not avoid a change when a host fails.
- These are upstream prices. Our margin and the OpenRouter fee are not in the numbers.
- Reasoning passback adds about 240,000 cached tokens per run, with 300 reasoning tokens per step. That is less than $0.002 on the recommended hosts.

## 5. Recommendation

### 5.1 Host order for agent work

1. **`sail-research/fp4/us`**: low error rate, own ZDR, 171 tok/s, lowest cost of the checked hosts with own ZDR, without the Fireworks Spot tiers. Weak point: first token 0.8 s. In November the non-US variant had 90 % uptime on one day (`PROVIDER_PICK.md`).
2. **`particle-ai/us`**: low error rate, own ZDR, fast first token, accepts strict schemas and `parallel_tool_calls`.
3. **`fireworks`** (standard, over OpenRouter): 0.03 % errors, own ZDR, accuracy tested by a third party.
4. **`fireworks/serverless`** (direct): when OpenRouter or our account there fails. Same price.

EU mode: only `inceptron/fp4`. If it fails, stop or ask. Do not leave the EU silently.

Before we switch: run `scripts/provider_pick.py` in the production container for these hosts. It uses paid calls, so I did not run it. Add a test with several turns that sends the reasoning back.

### 5.2 Routing rules

1. Choose the host once per conversation. Keep it until it fails.
2. After a failure, keep the new host for the rest of the run. Do not go back to the first host.
3. Send one key per conversation: `session_id` to OpenRouter, `prompt_cache_key` or `x-session-affinity` to Fireworks. Make the key from a hash, as `chat_session_key` does.
4. Keep `order` + `allow_fallbacks: false` + `zdr: true` + `require_parameters: true`. This also avoids Auto Exacto, which can change the host in the middle of a run (DOCUMENTED, same page as in 3.1).
5. Rank hosts by the cost of an agent turn, with the cache price. Use `turn_cost_usd` with 95 % cache.
6. First remove hosts with a median error rate above 0.3 %, uptime below 99 %, or fewer than 50 tok/s at p95 (Sail has 63, Particle 59). These limits are my proposal.
7. Do not send `parallel_tool_calls: true`. The field removes most hosts. 1214 already calls tools in parallel without it (GUESS: OpenAI default, not tested per host).
8. Try the next host of 1214 before another model.

## 6. What to copy

"Our own" means that no foreign code is needed.

| # | Idea | Source | Our file | Status today (checked) | Expected effect on DeepSeek | Effort | Prio | Licence |
|---|---|---|---|---|---|---|---|---|
| 1 | Forward `reasoning_content` for DeepSeek and Kimi K2 when `tools` are set | DeepSeek thinking guide | `api_server/routers/ai/openai_compat.py`, `tests/test_openai_compat.py` | MISSING: server deletes it | The model sees its own plan in long tool loops, as DeepSeek requires | S | P1 | our own |
| 2 | Pass `profile:standard` to the API unchanged | our CHAT-129 | `runtime/backend.py` `resolve_model` | BROKEN: becomes `primalabs/mxfp4` | Agents use the tested chain | S | P1 | our own |
| 3 | Rank by agent-turn cost with the cache price | `model_info/profiles.py` | `model_info/service.py:516`, `runtime/backend.py:397` | PARTLY: only in the profile fallback | About 60 % lower run cost against today's pick | S | P1 | our own |
| 4 | Send only exact `fireworks/serverless` to the direct endpoint | finding F | `api_server/chat/upstream.py:34` | BUG | Correct price and speed. Opens Spot and Flex | S | P1 | our own |
| 5 | New agent chain (5.1), without `relace/fp4`. Decide on Morph | section 3 | `profiles.json` in `chuk_chat_model_list` | OLD: head of chain is gone | Fewer bad calls, clear ZDR | S | P1 | our own |
| 6 | Conversation key on the OpenAI route | OpenRouter and Fireworks cache docs | `openai_compat.py` `_produce`, `pai/model.py` | MISSING | Better cache on Fireworks direct and on unpinned requests | S | P2 | our own |
| 7 | Remember the host that served, per conversation | section 2.5 | `multiplex.py` `_escalate`, or the runtime | MISSING | No return to a bad host, fewer cold starts | M | P2 | our own |
| 8 | Treat `invalid_provider` as "host gone": drop the pin, load the catalogue again | finding E | `model_fallback.py`, `host.py:1980` | MISSING | A run survives a removed host | S | P1 | our own |
| 9 | Replace the dead `mistral-small-2603` fallback. For 1214, try 1214 on other hosts first | finding E | `runtime/backend.py` `TOOL_CALL_CAPABLE_MODELS` | BROKEN: not in the catalogue | A real second model | S | P2 | our own |
| 10 | Detect DSML tags in `content` and repeat the call. Count them per host | vLLM 73872 | `loop.py`, or the stream core in `multiplex.py` | MISSING | No silent stop in long runs | M | P2 | idea only |
| 11 | Store the tool-call error rate per host (bad JSON, unknown name, schema mismatch) | OpenRouter Auto Exacto method | `api_server/services/analytics.py` | MISSING: `served_provider` exists, no error count | Our own quality numbers for our own tools | M | P2 | idea only |
| 12 | Flex for automations that nobody watches | Fireworks pricing | `profiles.json`, second profile | MISSING, needs item 4 | About 40 % below Fireworks standard | S | P3 | our own |

## 7. Open questions and limits

- I made no model call. The effect of missing reasoning on 1214 is not measured. A test with and without item 1 is needed.
- I did not check if Sail, Particle and Inceptron really put `reasoning_content` into the prompt. Run a paid test after item 1.
- The tool-call error rates come from other customers. They depend on their schemas.
- 1214 is nine days old. Eight days of data is little.
- I did not read our production `usage_logs` or the agents database. So I do not know which host our real runs used, or their real cache hit rate. `docs/PROVIDER_PICK.md` has a ready query.
- The Spot test of finding F used a stub for the key and the model ID. The slug check is the real code.
- I did not find how much our OpenRouter account allows for Safety Retention, or if Morph has a special agreement. Ask OpenRouter.
- `melious` (EU, direct) is in our code but not in the live catalogue. So the server probably has no key for it (GUESS).
- Host names and prices changed within eight days (`relace/fp4` is gone). Repeat the pick at least weekly, or automate it.
