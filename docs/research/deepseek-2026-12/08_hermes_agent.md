# 08 Hermes Agent (Nous Research): what to copy for DeepSeek

Date: 2026-12-23. Task: CHAT-424, part 08.
Clone: `_scratch/ext/hermes-agent`. Old commit `9302ba9e` (2026-11-03), new commit
`6b9936c12c3a` (2026-12-23, main, after release v1.0.8). Hermes paths and lines below are
from the new commit. Our paths: `RT` = `agents/runtime/src/chuk_agents_runtime`,
`API` = the api_server repo (head `6b2f514`, 2026-12-23).
Licence: MIT for the source code. A new notice excludes only their Google OAuth client.

**Status of our code.** I read our code at `fef7a74a8` (chuk_chat) and `6b2f514` (api_server). While I
worked, other agents changed the working trees. I read those uncommitted changes at the end. "PENDING"
means: a fix is in the working tree, not committed, and I did not test it.

## 1. Result

1. **Our reasoning passback did nothing.** The runtime sends `reasoning_content`, but the committed
   API route deletes it. Report 16 found the same. A fix is PENDING. It sends `""` for a turn without
   thinking, and Hermes says that hosted DeepSeek V4 refuses `""`. Test this before the deploy.
2. **DeepSeek V4.1 Flash sometimes writes tool calls as text (DSML).** One Hermes user counted 3
   in about 2,000 turns. Our own runs show 0 so far (report 17). We have no code for this case. The
   run ends and shows raw markup (report 02).
3. **Our tool results are cut much harder than in Hermes.** A 20,000 character `read_file` result
   becomes 5,257 characters. A browser page is cut to 6,000 characters and the rest is lost.
4. **A reply that hits the output limit ends our run.** Hermes continues it up to 4 times.
5. **Hermes removed all its single-step browser tools.** One tool that runs a Python script
   replaced them. They measured 60 to 66 % fewer tokens with the same success.
6. No Hermes test used DeepSeek V4.1 Flash 1214. All transfers to 1214 are our inference.
7. The learning loop helps memory. The benefit of self-written skills is small or unproven.
8. We are already better in: answer check, browser disguise, live takeover, long-outage retry,
   failed-action footer, direct call of a deferred tool, and stream-cut detection.

## 2. What is new since 2026-11-03

Source: GitHub release pages, read 2026-12-23. All DOCUMENTED.

- Releases v0.23.5 (11-28), v0.23.6 (12-02), **v1.0.0 "Olympus" (12-08)**, then v1.0.1 to v1.0.8
  (12-11 to 12-20). The Python diff between our two commits is 12,246 files. Most of the work is
  desktop, gateway and plugins, not the loop.
- **Prompt cache life cycle** (#156101, #156455): one clock per chat, keep-alive calls only while
  they cost less than a new write, prune of old tool output only when the cache is cold.
- **No step limit** for the main agent and for subagents (#164764). The old limit of 250 cut work.
- **Smaller tool list**: about 2,600 fewer prompt tokens per request (#152464, #153254, #152474).
- **Safer tool calls**: a missing argument is refused with its name (#153189). A similar tool name
  is no longer run as another tool (#161315). A repeated call is steered and does not end the turn.
- **Subagents can continue** after a crash (`delegate_task(action="continue")`, #154163).
- Built-in `browser_*` tools are gone. `browser_exec` is the only core browser tool
  (`hermes_cli/config_defaults.py:406`).
- `execute_code` keeps a session kernel: variables stay between calls (#96787 for the default).
- Old tool output that compaction drops goes to disk with a pointer (#156455, #157395).
- New `evals/` results that matter for us: `core_tool_deferral`, `tts_connections_deferral`,
  `delegation_grouping`, `schema_dedupe`, `reasoning_replay`.

## 3. DeepSeek and cheap models in the code

### 3.1 Provider profile

`plugins/model-providers/deepseek/__init__.py` (DOCUMENTED, code):

- It always sends `thinking` explicitly (`always_emit_toggle=True`). Without the field the server
  thinks by default and the user's "off" setting has no effect.
- Efforts: `("low", "medium", "high", "max")`, `xhigh` becomes `max`
  (`agent/reasoning_effort.py:86-87`). A clamp goes to the next weaker level, never up.
- `unsupported_response_formats=("json_schema",)`: the direct API takes only `json_object`.
- Version-less ids such as `deepseek-flash` need their own entry. A rule on `deepseek-v` misses them.
- Silence limit for DeepSeek streams: 600 s (`agent/reasoning_timeouts.py:21-25`), because it can
  think for a long time. Ours: `FIRST_EVENT_TIMEOUT_S = 45` (`RT/loop.py:414`), but this is only the
  time to the first event, so it is not the same limit.

### 3.2 Reasoning passback, and our bug

Hermes, `agent/message_sanitization.py:693-707` and `:964-998` (DOCUMENTED):

```python
("deepseek", frozenset(), frozenset({"deepseek"}), ("deepseek",), ("api.deepseek.com",)),
...
# Must-echo tier: every assistant turn carries the field; " " (not "") when there is no
# text, because DeepSeek V4 rejects empty string (#17341) and a legacy "" pad upgrades.
api_msg[RC] = text if text is not None else " "
```

They rebuild the field after a model switch (`reapply_reasoning_echo`), and they learn at run time
when a route rejects it. PR #148032 (2026-11-02, not in the head we read) adds one detail. A
self-hosted server renders `" "` into the prompt, so there the pad breaks the cache. An absent field
or `""` gives the exact old text.

**Ours.** `RT/pai/model.py` (`needs_reasoning_passback`) and `RT/pai/convert.py:110` send the field.
Then `API/routers/ai/openai_compat.py` builds each assistant message again with only `content` and
`tool_calls`. Its docstring says: "Message-level extras (`name`, `reasoning_content`, `refusal`, ...)
are dropped." The test `API/tests/test_openai_compat.py:604` checks that the text "private thoughts"
does not go upstream. The WebSocket route keeps only `reasoning_details`
(`API/routers/ai/multiplex.py:1888-1904`), and only signed or encrypted blocks reach the client.

- Evidence: DOCUMENTED (our committed code and our test). I did not watch a live request.
- PENDING: the route now keeps the field when the request has tools and the model is DeepSeek or Kimi K2.
  `fill_reasoning_content` in `API/chat/reasoning_details.py` adds `""` where the field is missing.
- Effect: `docs/agents/AGENT_MODEL.md` ("Reasoning passback") describes a feature that does not work
  end to end. The official DeepSeek rule says that the API can answer 400 without the field. We get
  no 400, so the upstream providers accept the gap in silence. The model then plans each step without
  its earlier plan. How much quality this costs is unknown (GUESS: it matters most in long tasks).
- **Conflict about `""`.** Hermes reports that hosted DeepSeek V4 refuses `""` and needs `" "` (#17341,
  about V4 Pro, older than 1214). Report 02 (5.2) found that `""` counts as present in the recipe code. Both can be
  true for different hosts. Pydantic AI 2.51 also fills with `''`. One live request per host answers it.
- How to prove it: `evals/reasoning_replay/harness.py` (MIT, standard library only) measures if a
  provider reads replayed reasoning. It compares `prompt_tokens` with and without a 400 token trace.
  Run the same test through our route for each provider that serves 1214.

### 3.3 Tool calls that arrive as text (DSML)

- MEASURED by one user: `deepseek-v4.1-flash` through OpenCode Go, about 2,000 turns in 48 hours,
  1,885 with normal tool calls, **3 with DSML text**. All three were the first call of a fresh
  session with 2,100 to 3,000 input tokens. `finish_reason` was `stop`.
  <https://github.com/NousResearch/hermes-agent/issues/167626> (comment of 2026-12-11)
- REPORTED dialects: `<｜DSML｜ calls>` (with a space), `<｜DSML｜calls>`, `<｜｜DSML｜｜ calls>`,
  `<｜DSML｜tool_calls>`, and the older `function<｜tool▁sep｜>name`.
  <https://github.com/NousResearch/hermes-agent/pull/171880> (2026-12-17),
  <https://github.com/NousResearch/hermes-agent/pull/160553> (2026-11-26)
- In a cron job this is worse: the text counts as a good answer, and nothing was done (PR 171880).
- Hermes has three open designs: strip and retry (#132557), parse into real calls (#113737), and widen
  the pattern (#171880). **None is in the head we read** (no `dsml` match in `agent/`, `tools/`,
  `providers/`). Their rule: parsing belongs to the endpoint.
- PR #113737 has the best logic. Parse only complete blocks, only when `tool_calls` is empty.
  Report a cut block as `length`. Respect `string="true"` and `string="false"`.
- **Ours:** no match for `dsml` in `agents/`, `lib/` or the api_server. We own the endpoint, so the
  api_server is the right place. The runtime needs a second guard: a DSML answer is never final.

### 3.4 Argument repair

- `tools/arg_coercion.py:22` turns a JSON string into an array or an object, wraps a single value
  into a list, and reads type unions such as `["integer", "null"]`.
- **Ours at `fef7a74a8`, MEASURED** (I ran `_coerce_args` from `RT/registry.py:465`):
  input `{'a': '["x"]', 'o': '{"k":1}', 'n': '4', 'u': '5'}` gives
  `{'a': '["x"]', 'o': '{"k":1}', 'n': 4, 'u': '5'}`. Arrays, objects and unions stay strings.
  Three tools repair this themselves (`todo.py:60`, `ask_user.py:122`, `subagents.py:1502`).
  MCP tools do not. PENDING: arrays and objects are now parsed. Type unions such as `["integer", "null"]`
  and JSON strings inside a list are still open. DeepSeek's DSML format marks each parameter as string or JSON, so a wrong
  mark gives exactly this error (GUESS for the frequency).
- Broken JSON: Hermes retries 3 times in silence, then sends an error result, at most 2 rounds
  (`agent/turn_tool_validation.py:103`). We always send an error result. That is simpler and fine.
- Wrong names: Hermes repairs only another spelling of the same name (`WriteFile`, `write-file`,
  `terminal" parameter=...`) and adds "Did you mean" for the rest
  (`agent/agent_runtime_helpers.py:2054`). We returned only `unknown tool: <name>` (`RT/registry.py:168`). PENDING: a "Did you mean" hint, and errors that
  name the missing or unknown field.

### 3.5 Prompt blocks per model family

`agent/prompt_builder.py` (DOCUMENTED). DeepSeek gets four blocks:

| Block | Line | Core sentence |
|---|---|---|
| Tool-use enforcement | 390 | "Never end your turn with a promise of future action — execute it now." |
| Finishing the job | 429 | "NEVER substitute plausible-looking fabricated output" |
| Parallel tool calls | 457 | "When in doubt and the calls are independent, batch them." |
| Execution discipline | 479 | mandatory tools for arithmetic, read-back after an external write, compare counts, keep identifiers literal |

- The reason for DeepSeek is in the comment above line 479: test traces showed "DeepSeek/Kimi doing
  financial math in prose, skipping read-back verification after external writes". REPORTED, no number.
- **MEASURED counter-example** (lines 404-407): on Nemotron 3.5 Super VL, 5 runs with the blocks and
  5 without. The pass rate moved by less than 1 point on SWE-bench Verified, SWE-bench Pro and
  GDPval, and by +3.7 on Terminal-Bench 2.1 (p = 0.14). So do not expect much from such text.
- **Ours:** `RT/prompt.py` has the same ideas for "act, do not describe". Missing: read-back after an
  external write, declared totals against counted items, literal identifiers, arithmetic by tool.
- **Our prompt contradicted itself** (PENDING fix: one rule now says both). One line said "Do one step at a time. Read the tool result
  before the next step." The next line said "Call independent tools in the same round"
  (`RT/prompt.py:48-49` at `fef7a74a8`). A cheap model can follow the first line and lose all parallel calls.

### 3.6 Cache rules

- Hermes treats an automatic cache as warm for 30 minutes and rewrites old tool output after that.
  **REPORTED against it:** DeepSeek through OpenCode Go keeps the cache for 85 to 90 minutes. After
  more than 90 minutes the hit rate was 0 %, and a cold prompt of 139,000 tokens needed 18.6 s to the
  first token, against 7.0 s warm. <https://github.com/NousResearch/hermes-agent/issues/163357>
- Data for 1214 exists only from one Venice route: misses after gaps of 3 to 286 s in a very small
  sample. <https://github.com/NousResearch/hermes-agent/issues/173806>. The lifetime depends on the host.
- **Ours:** `idle_drop_seconds = 1800` (`RT/context.py`) says "the provider cache is cold after such a
  pause anyway". Report 17 measured our route: 83 % from the cache after less than 10 minutes, 1 % after more than
  2 hours. The range between 30 minutes and 2 hours is open. The reports above also contradict "minutes only"
  in `COMPETITOR_IDEAS_2026-11-24.md` section 6.
- Hermes keeps the `tools` array fixed. A deferred tool runs through the bridge `tool_call`. Ours adds
  a found tool to `tools`, which costs one full cache miss per discovery. We know this
  (`docs/PYDANTIC_AI_LOOP.md`, section 14).
- Our last step takes all tools away (`RT/loop.py`, `_wrap_up`). This also changes `tools`, so the most
  expensive prompt of the run is a full miss. `tool_choice: "none"` does **not** help: DeepSeek then leaves the
  tool block out as well (report 01). Keep the tools and `auto`, send the last-step note, and refuse a call.

## 4. The agent loop

| Topic | Hermes | Ours | Better |
|---|---|---|---|
| Step limit | none by default (`max_turns: None`, `config_defaults.py:62`) | 50 for the main agent, 40 for a child | Hermes for long tasks |
| Child token limit | none; idle detection | 300,000 tokens, **cached input counts in full** (`RT/loop.py:1826`) | Hermes; see 4.1 |
| Reply cut at output limit | continue up to 4 times; reasoning off when only thinking came (`agent/turn_truncation.py:307`) | run ends (`RT/loop.py:1596`) | Hermes |
| Cut tool call | same request again with a larger output limit, up to 4 times (`:412`) | text before the call becomes the final answer | Hermes |
| Empty reply | nudge after tools, 2 for thinking only, 3 retries with cost limit, then fallback model (`agent/turn_empty_response.py:268`) | one nudge, then the run ends without an answer | Hermes |
| Announce-only answer | regex on the last 160 characters ("let me now", "I'll now"), English only, 2 nudges (`agent_runtime_helpers.py:2808`) | none, except the answer check for web tasks | both weak |
| Repeated call | notice at 3, **call not run** at 5, finds cycles of 2 to 4 calls, replaces a repeated result with a stub (`agent/tool_guardrails.py:42-57`) | advice at 3, 5, 8; the call always runs; A-B-A-B is not found (`RT/loop.py:524`) | Hermes |
| Text repetition | stops a stream that repeats itself (`agent/repetition_guard.py:163`) | none | Hermes |
| Parallel tools | 8 workers; writes to different files in parallel | 10; only read tools; order kept | equal |
| Check before the end | off by default: "the nudges proved more noise than signal" (`config_defaults.py`, `verify_on_stop`) | answer check by a second call with high reasoning, for web tasks (`RT/answer_check.py`) | ours |
| Failed writes | footer for file edits | footer for files, mail and publish (`RT/loop.py`, `_failed_footer`) | ours |
| Provider outage | 3 retries, then 5 cycles of 15 to 60 s | 30 min, or 3 min when a person waits (`RT/model_retry.py`) | ours |
| Stream without end marker | partial text becomes the answer in one path | the API marks it as interrupted, and the loop asks again | ours |
| Limit reached | summary call | tools off, plus a note that names an automation that was not created | ours |

### 4.1 Child limit in money

`_response_tokens` adds the whole prompt of each round. A child with an average prompt of 15,000 tokens
stops after about 20 rounds. With 90 % cache hits and the prices in our notes ($0.30 and $0.006 per
million), 300,000 input tokens cost about $0.01. The limit protects almost no money and cuts real work.
This is arithmetic, not a measurement.

### 4.2 Tool result size

- Hermes (`tools/results.py:59-73`): `read_file` and `skill_view` are never cut; other tools 100,000
  characters; MCP 50,000; one turn 200,000. The limits shrink with the context window.
- **Ours, MEASURED** (I ran `RT/tool_spill.py`): a `read_file` result of 20,000 characters is stored with
  5,257. `read_file` allows 60,000 bytes (`RT/file_edit.py:36`), but the model sees 4,096 from the
  start and 1,024 from the end. It then needs `read_tool_result`, which is itself a deferred tool
  (`RT/tool_spill.py:359`) and returns 4,096 characters by default.
- A file of 20,000 characters is about 5,000 tokens. Later rounds read it from the cache at 2 % of the
  price. An extra round costs more than the text that we save (GUESS, easy to test).

### 4.3 Context compressor

- MEASURED (`evals/compaction/results/SCORECARD-2026-08-15.md`, 4 transcripts of 500,000 tokens, 15
  questions each): short tail + history search 68.3 % recall with 49,000 tokens; old large tail 45.8 %
  with 162,000 tokens. The model for the answers is not a DeepSeek model.
- The **anchor index** (`agent/anchors.py`, 81 lines, no model call) collects commits, paths, URLs, issue
  numbers and error names with regular expressions, and adds them to the summary. On one transcript
  recall went from 23.3 to 60.0 %, and from 46.7 to 80.0 % with search.
- Ours has the short tail (10,000 tokens), background summary, fixed sections and cooldown. Missing:
  the anchor index, and a sentence in the summary that names the place to search.
- Our tier 1 writes "…[N chars dropped by the context ladder]…" into old `write_file` arguments
  (`RT/context.py:2252`). A cheap model can copy this into a new file. Hermes refuses such a call
  (`agent/tool_dispatch_helpers.py`, `_pruned_arguments_block`). We have no such check.

### 4.4 execute_code and codemode

Both run a Python script that calls tools. Hermes offers it as a direct tool, keeps variables between
calls, and includes a shell. Ours (`RT/codemode.py`) works without network, asks the approval policy for
each write and marks untrusted output. That is safer. But it is a deferred tool, it loses all variables,
and it has no browser tools. Users of Hermes also report that DeepSeek V4 Flash still makes 8 single
calls instead of one script (<https://github.com/NousResearch/hermes-agent/issues/48195>, 2026-06-18).
So a prompt rule alone is not enough.

### 4.5 Subagents

- MEASURED (`evals/delegation_grouping/results/2026-11-09/README.md`, 84 runs): a cheap parent
  (gpt-6-luna) got the results in the right groups in 9 of 21 runs. A clearer schema text gave 21 of 21,
  and 14 % fewer tokens. The strong parent was already at 20 of 21. Lesson: state the choice and its
  cost in the tool schema.
- Ours has schema output with one correction, stall detection, git worktrees and a shared stable system
  prompt for all children, so siblings share a cache prefix. Missing: `continue` for a finished or
  stopped child.

### 4.6 Deferred tools

- MEASURED (`evals/core_tool_deferral/results/SUMMARY.md`, 288 runs, 2026-08-29): accuracy 0.923 with all
  tools against 0.916 with deferral; 7 to 23 % fewer tokens; 1 to 2 more rounds.
- **One tool must stay visible: the question tool.** Deferred, the models used it in 7 of 18 runs.
  Visible, in 18 of 18. **We defer `ask_user`** (`RT/ask_user.py:257`).
- MEASURED (2026-11-09, 156 runs): a weak model (qwen3.8-27b) dropped from 38 to 33 of 39 tasks and
  used 94,522 instead of 42,611 tokens per finished task, because it never searched for one tool.
- Our loop runs a deferred tool that the model names directly. That is better than the bridge.

## 5. Browser

| Question | Hermes | Ours |
|---|---|---|
| Backend | `browser-harness` over CDP; local Chromium, own profile copy, Browserbase, Browser Use cloud, Firecrawl | Playwright MCP with Google Chrome on Xvfb in the container; `browser_task` with browser-use as a fallback |
| Tool shape | one tool, `browser_exec(code, session, timeout_s)` | about 24 tools, each action is one round |
| What the model sees | only what its script prints | page snapshot, cut to 6,000 characters |
| Element address | CSS selector or JavaScript; coordinates from the accessibility tree | `ref` from the snapshot |
| Text-only models | "Work text-first": `page_info()`, `js()`, `fill_input()` (`tools/browser_use_cli.py:1203`) | snapshot is text |
| Vision | screenshot is attached when the model takes images | screenshot as a file for the user |
| Disguise | none in core; cloud providers or the user's own profile | measured fingerprint work in `agents/sandbox/docker/browser-mcp.sh` |
| Login | vault that fills the form; private field for codes | vault plus live takeover by the user |

- MEASURED (`evals/browser_use/README.md`, August 2026, 6 hard tasks, 3 runs each, simple sites without
  bot protection):

| Model | 12 tools: ok, tokens, calls | 1 script tool: ok, tokens, calls |
|---|---|---|
| Opus 4.8 | 18/18, 64,594, 4.1 | 18/18, 25,934, 2.0 |
| Kimi K3 | 18/18, 56,464, 5.3 | 18/18, 19,230, 2.4 |
| Qwen3 Coder 30B (easy tasks) | 13/14, 60,068, 5.7 | 10/11, 58,763, 6.8 |

- The gain needs a model that writes good code. The 30B model gained nothing. No DeepSeek data. Kimi K3
  is the nearest open model, so a gain for 1214 is likely but is a GUESS.
- Safety cost: a script can click, type and send. Hermes checks the whole script text once
  (`_exec_refusal`, line 996). Our approval classes work per action, so a script tool needs a rule:
  reading scripts are free, and a script that acts needs the browser-act approval.
- **Our cut is harmful.** `RT/mcp_client.py:92` cuts each browser result to 6,000 characters and says
  "return fewer fields or fewer rows". This fits `browser_evaluate`. It does not fit a snapshot: the
  `ref` values below the cut do not exist for the model. The spill then cuts again to about 5,100, and the
  spill file holds only the 6,000.
- Our browser result fold (newest 3 whole, steps of 5) is good and has no Hermes counterpart.

## 6. Skills and learning: measured or claimed

- CLAIMED: "about 40 % faster with own skills". Articles repeat it. I found no method and no data.
- MEASURED, personal agents: PAST-Bench (<https://arxiv.org/abs/2608.04003>), Hermes with **DeepSeek V4
  Pro**, retained experience off and on: overall 0.50 to 0.67. Memory +0.33, update +0.18, procedures
  +0.12, information gathering +0.06. So most of the gain is memory, not skills.
- The same paper found that corrected facts stay active in old notes, and that the agent often plans
  before it reads its memory. Its improved version was not stable: 0.15 ± 0.06 against 0.13 ± 0.04.
- MEASURED, skills in general: SkillsBench (<https://arxiv.org/abs/2602.12670>): human-written skills
  +16.2 points on average; self-written skills no average gain. The authors of a later paper note that
  those skills were written before any feedback.
- MEASURED, risk: SkillMisevo-Bench (<https://arxiv.org/abs/2608.12851>): all 21 tested combinations wrote
  unsafe skills after unsafe tasks, and 15 carried the harm into a new session. Hermes with its native
  loop was one of them (model MiniMax M2.7). A check at write time and at load time cut the harm from
  21.3 to 4.0 %.
- Hermes itself leaves the skill merge pass off (`curator.consolidate: False`).
- **Ours** has the same loop (`RT/background_review.py`, `skill_manage.py`, `skill_curator.py`), plus a fix
  after a user correction (`skill_selffix.py`) and stricter rules for facts about the user. It is not
  worth more work now. Measure use and success per skill first.

## 7. How much does the harness matter?

- Composio test, read 2026-12-23: DeepSeek V4 Pro reached 50 to 60 % in 8 harnesses (30 tasks, Hermes
  56.7 %). The spread is 3 tasks, so it is noise. <https://composio.dev/bench/models/deepseek-v4-pro>
- Hermes Index, October 2026: "DeepSeek V4.1 Flash" 36.9 points at $0.26 per task, Claude Opus 5.5 63.3 at
  $4.99. The build is not named, and it cannot be 1214.
  <https://alphasignal.ai/news/nous-research-s-hermes-index-ranks-ai-agents-by-score-and-real-cost>
- Conclusion (GUESS): fix defects that lose work first. Prompt texts and new loop ideas come after that.

## 8. What to copy

All Hermes items are MIT. "Status" was checked in our code on 2026-12-23.

| # | Idea | Source | Our file | Our status | Expected effect on DeepSeek | Effort | Prio |
|---|---|---|---|---|---|---|---|
| 1 | Forward `reasoning_content` upstream; settle `""` or `" "` per host; then measure who reads it | `agent/message_sanitization.py:693-998`, `evals/reasoning_replay/` | API `routers/ai/openai_compat.py`, `multiplex.py` | dropped by the route; PENDING, value for an empty turn not proven | the model keeps its plan between steps | S + S test | P1 |
| 2 | Parse complete DSML blocks into tool calls, report a cut block as `length`; the runtime never accepts DSML as an answer | PR #113737, #171880 | API stream code, `RT/loop.py` | missing | about 1 in 700 turns for one user, 0 in our logs; stops silent failure of automations | M | P1 |
| 3 | Continue a cut reply (max 4), retry a cut tool call, thinking off after a thinking-only cut | `agent/turn_truncation.py:307-455` | `RT/loop.py:1596` | run ends | long files and reports finish | M | P1 |
| 4 | Turn string arrays, objects and unions into real values | `tools/arg_coercion.py` | `RT/registry.py:465` | PENDING for arrays and objects; unions and nested values open | fewer failed MCP calls | S | P1 |
| 5 | Do not cut `read_file` and `skill`; larger limit per tool | `tools/results.py:59-120` | `RT/tool_spill.py` | all cut at 5,120 characters | fewer rounds, better edits | S | P1 |
| 6 | Snapshot: no 6,000 cut, or cut at element borders with a way to read on | own finding | `RT/mcp_client.py:92,2809` | rest is lost | the model can reach elements low on the page | S | P1 |
| 7 | One browser tool that runs a script | `tools/browser_use_cli.py:1030-1290` | new tool, `RT/codemode.py`, `RT/action_policy.py` | missing | up to 60 % fewer tokens (measured on Kimi K3) | L | P1 as a test |
| 8 | Keep `ask_user` and `read_tool_result` visible | `core_tool_deferral/results/SUMMARY.md` | `RT/ask_user.py:257`, `RT/tool_spill.py:359` | deferred | questions as a card, one cache miss less | S | P2 |
| 9 | Remove "Do one step at a time" | `agent/prompt_builder.py:457` | `RT/prompt.py:48` | PENDING | more parallel calls | S | P2 |
| 10 | Loop guard: do not run identical call 5, find cycles of 2 to 4 | `agent/tool_guardrails.py` | `RT/loop.py` `_track_call` | advice only | less waste in browser loops | S-M | P2 |
| 11 | Count child tokens by cost or without cached input; higher step limit with a cost limit | #164764 | `RT/subagents.py:111`, `RT/loop.py:1826` | cached input counts in full | children finish | S | P2 |
| 12 | Anchor index and search pointer in the summary | `agent/anchors.py` | `RT/context.py` | missing | exact paths and links survive | S | P2 |
| 13 | Refuse a write that contains our own truncation marker | `agent/tool_dispatch_helpers.py` | `RT/file_edit.py`, `write_file` | missing | no damaged files | S | P2 |
| 14 | Empty reply: 2 nudges, then the fallback model | `agent/turn_empty_response.py` | `RT/loop.py:1603` | 1 nudge, then no answer | fewer runs without an answer | S | P2 |
| 15 | Last step keeps the tools and refuses calls (not `tool_choice: "none"`) | own idea from 3.6, report 01 | `RT/loop.py` `_wrap_up` | tools removed | no full cache miss at the end | S | P2 |
| 16 | Measure the cache lifetime of our route before the 30 minute cut | #163357 | `RT/context.py` `idle_drop_seconds` | assumed cold | fewer slow first answers | S | P2 |
| 17 | Short rules: read back external writes, compare counts, keep identifiers | `agent/prompt_builder.py:522-537` | `RT/prompt.py` | missing | unclear; test it, Nemotron showed no gain | S | P3 |
| 18 | "Did you mean" for a wrong tool name | `agent/agent_runtime_helpers.py:2054` | `RT/registry.py:168` | PENDING | saves a round | S | P3 |
| 19 | Stop a stream that repeats itself | `agent/repetition_guard.py` | `RT/loop.py` | missing | rare, but expensive without a limit | S | P3 |
| 20 | `continue` for a finished or stopped child | `agent/subagents/continuation.py` | `RT/subagents.py` | missing | no restart from zero | M | P3 |

Do not copy: `verify_on_stop` (they turned it off), micro-compaction (breaks the cache each turn), the
English-only regex for announced actions (our users write German), the merge pass for skills, no step
limit without a cost limit.

Order: finish 1, 4 and 9 (PENDING). Then 5 and 6, which are small, then 2 and 3. Test 7 on its own with their 11 browser
tasks (`evals/browser_use/tasks/`, MIT) against our Playwright tools on 1214.

## 9. Where our design is already better

- The answer check compares the draft with the request and with the tool log. Hermes has no such check.
- The browser hides automation signs, and the user can take over the live view.
- A model outage does not end an automation for 30 minutes, and a waiting person gets an answer after 3.
- Each tool call has a stored result, also after a stop ("outcome unknown, check first").
- Codemode asks for approval inside a script and works without network.
- Found tools stay declared in a fixed order, so there is one cache miss per discovery and not several.

## 10. Contradictions with our current documents

1. `docs/agents/AGENT_MODEL.md`, "Reasoning passback": the committed route removes the field (section 3.2).
2. `docs/agents/COMPETITOR_IDEAS_2026-11-24.md`, section 6: "cache for minutes only" against reports of 85 to
   90 minutes on one host.
3. `docs/research/HERMES_AND_OTHER_AGENTS.md` says that background review, `skill_manage`, codemode and
   the curator are missing. They exist now. The table is old.

## 11. Open questions and limits

- I did not send a live request. The passback bug comes from code and our own test, not from a capture.
- No published result for 1214 in Hermes. All effects in section 8 are inference, except where a model is named.
- The DSML rate comes from one user and one gateway. Report 17 found none in our stored answers.
- Unknown: which of our upstream providers read `reasoning_content`, and which refuse `""` or `" "`.
- The browser test data of Hermes is from August 2026, on easy sites. Their raw files are lost.
- I read the release notes of v1.0.0 to v1.0.8 and the loop, compressor, browser, tool and eval code. I did
  not read all merged pull requests (about 5,300). The full notes for v1.0.1 and later come with v1.1.0.
- The GitHub API limit stopped my issue search, so I used the web pages. There can be more DeepSeek issues.
- Our own checks ran only pure functions (`_coerce_args`, `ToolSpill.spill`). Helper files:
  `_scratch/deepseek-research/08/`.
