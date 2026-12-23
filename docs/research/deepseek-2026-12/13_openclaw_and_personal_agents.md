# 13. OpenClaw and other open-source personal agents

Date: 2026-12-23 (CHAT-424). Earlier reads: `docs/agents/COMPETITOR_IDEAS_2026-11-24.md` section 2 and
`docs/research/AGENT_COMPETITORS_2026-10.md` section 2.3. This report holds only what is new or was not covered.

Marks: MEASURED, DOCUMENTED, REPORTED, GUESS (see the brief). "OC" = OpenClaw, commit `7ad9308` (2026-12-23).
"#123" after OC = an issue or PR in `github.com/openclaw/openclaw`. `RT/` = `agents/runtime/src/chuk_agents_runtime/`,
`API/` = the `api_server` repo, `EX/` = `agents/executor/src/chuk_agents_executor/`, `host/` = `agents/host/src/chuk_agents_host/`. "Us" = the working tree on 2026-12-23, about 19:45 CET, with open edits of other agents.

**Limits of the read.** The OC tree is larger than 675 MB, so I fetched only selected folders (no tests). nanobot, NanoClaw,
Agent Zero and PicoClaw are full shallow clones. ZeroClaw and IronClaw: README, releases and issues only. I ran no foreign code.

## 1. Result

1. **OC has a specific set of repairs for DeepSeek, and most were paid for with lost runs.** The best parts for us: a guard
   for looping output, a separate retry text for each kind of broken turn, and a DSML filter. All MIT.
2. **Our API route calls an interrupted answer finished.** `insufficient_system_resource`, `aborted` and `error` become
   `stop`, or `tool_calls` with possibly cut arguments. I ran our function. nanobot had the same defect and fixed it on 2026-12-19.
3. **Our untrusted-data block lets DeepSeek's own role tokens through,** and a zero-width or full-width copy of the end tag. OC removes both.
4. **OC turns on code mode by default for all DeepSeek models.** We have such a tool, but only as an extra next to the normal tools.
5. **A thin harness loses on our model.** One tool and a 200-word prompt: 23.8 % against 28.9 % for DeepSeek Harness (V4.1 Flash). The ranges overlap.
6. **OC and nanobot both dropped the special heartbeat.** It is now a normal job. nanobot runs each job in a fresh context.
7. **Our automation result has no "the check failed" state.** A failed check can look like "nothing new".
8. Do NOT copy OC's schema flattening for DeepSeek. It caused a bug there, and 1214 reads `anyOf` as it is (report 02, 18).

## 2. Who is alive

GitHub API, read 2026-12-23. Stars can be bought. Use them only as a rough sign.

| Project | Stars | Licence | Last release | Alive? |
|---|---|---|---|---|
| [OpenClaw](https://github.com/openclaw/openclaw) | 396,661 | MIT | v2026.12.18 (12-22) | Yes, very: about 13,000 commits in December |
| [nanobot](https://github.com/HKUDS/nanobot) | 50,945 | MIT | v0.5.1 (12-14) | Yes: 545 commits in December |
| [ZeroClaw](https://github.com/zeroclaw-labs/zeroclaw) | 33,897 | MIT or Apache-2.0 | v0.9.1 (12-13) | Yes: 653 commits in December |
| [NanoClaw](https://github.com/nanocoai/nanoclaw) | 31,348 | MIT | v2026.11.0 (11-20) | Yes: 36 commits in December. Claude by default |
| [PicoClaw](https://github.com/sipeed/picoclaw) | 30,221 | MIT | v0.3.1 (07-03) | Asleep: last commit on main 2026-08-19 |
| [Agent Zero](https://github.com/agent0ai/agent-zero) | 20,212 | MIT | v2.16 (11-17) | Slow: last commit on main 2026-11-20 |
| [IronClaw](https://github.com/nearai/ironclaw) | 12,728 | MIT or Apache-2.0 | v1.4.1 (09-29) | Stopped: last commit on main 2026-09-10, but its daily DeepSeek test ran on to 10-22 |

I went deep on OpenClaw, nanobot and NanoClaw, and I used the failure lists of IronClaw.

## 3. OpenClaw: DeepSeek handling

### 3.1 Reasoning passback — DOCUMENTED

- Each DeepSeek row in `extensions/deepseek/openclaw.plugin.json` has `requiresReasoningContentOnAssistantMessages: true`,
  `defaultThinkingLevel: "high"`, `codeMode: "preferred"`, `maxTokensField: "max_tokens"`.
- For routes without such a row there is a list of ids (`packages/ai/src/transports/openai-completions-reasoning-replay.ts:2`).
  This list was the trap: `deepseek-flash` was not in it. One run lost 34 finished tool calls (OC #194555, 2026-11-07).
  Our rule is a name part (`"deepseek" in id`, `RT/pai/model.py`). It is safer than a list.
- Direct test in that issue: a tool turn without `reasoning_content` gives HTTP 400. With `reasoning_content: ""` it gives 200.
  nanobot fills `""` for the same reason (`providers/openai_compat_provider.py:945`). Report 08 found that Hermes uses `" "`.
  The two disagree about V4. Test it on our hosts.
- With thinking off, OC sends `thinking: {type: "disabled"}` and removes the effort (`src/plugin-sdk/provider-stream-shared.ts:548`).
- The passback of our own route was removed by `API/routers/ai/openai_compat.py`. An open edit in that repo repairs it now.

### 3.2 Tool schemas — do not copy

`src/plugin-sdk/provider-tools.ts:220` removes `anyOf` and `oneOf` for DeepSeek:

```ts
export const DEEPSEEK_UNSUPPORTED_SCHEMA_KEYWORDS = new Set(["anyOf", "oneOf"]);
```

It kept only the first object form at first. Valid Notion arguments then failed before they reached the tool (OC #143819, fixed
2026-09-10). The merged schema is "an approximation" in their own words. The 1214 encoder gives the schema to the model as plain JSON
(report 02), and five schema shapes made no difference (report 18). So the step has a cost and no known gain for us.
Exception (GUESS): a host with strict grammar can reject `anyOf`. Then clean it for that host only.

### 3.3 DSML: filter and recovery

- `packages/ai/src/transports/deepseek-text-filter.ts` (77 lines) hides DSML blocks in the text stream. It holds back a partial
  tag at a chunk border. `openai-completions-dsml.ts` (about 330 lines) turns a complete block back into tool calls. DOCUMENTED.
- Details that cost them bugs: three bar styles and a space after the marker (`<｜DSML｜ calls>`), wrappers `calls`, `tool_calls`, `tool_call`,
  `function_calls`; `string="true"` keeps an empty string; a native call wins over a recovered one; buffer limit 256,000 bytes.
- Still open there: a lone end tag stays in the text (OC #211335, 2026-12-03). ZeroClaw has no parser at all:
  the markup goes to the user and the turn counts as a success (zeroclaw #11130, open since 2026-09-25). REPORTED.
- Us: no detector in `RT/`, `API/` or the executor (grep `DSML`: 0 hits on 2026-12-23). Report 05 has the rates.

### 3.4 A retry text for each kind of broken turn — DOCUMENTED

`src/agents/embedded-agent-runner/run/incomplete-turn-recovery.ts:64-88`. Each case has its own short text and its own limit.

| Case | OC | Us |
|---|---|---|
| Only thinking, no answer | 2 retries | 1 retry, one general text (`RT/loop.py:477`, `state.nudged`) |
| Empty reply | 1 retry | the same single retry |
| Tool call written as text | "You wrote a tool call as text, so nothing ran for that call..." | nothing; the text is the final answer |
| `finish_reason: tool_calls` without a call | own text | with text: final answer |
| Broken or cut arguments | "...re-issue the call... with complete, valid JSON arguments" | bad JSON goes back as an error; a cut call ends the run |
| Ended after tools without an answer | after reads: go on with tools. After writes: answer without tools | the single general retry |
| Cut at the length limit | "Report only what the tool results show was done" | ends the run (`RT/loop.py:1591`) |

The useful idea: **after a write, the retry has no tools.** So a confused model can not send the mail a second time.

nanobot is better at the length limit (`agent/runner.py:200-300`, `templates/agent/length_recovery.md`). It goes on up to 3 times: it
continues the cut text from the exact end, or says "split large writes", or, when thinking used the budget, uses a lower effort.
On 1214 the effort is the first text of the prompt (report 01), so a lower effort costs a full cache miss. Use it only as the last try.

### 3.5 Loops in the output — MEASURED (not on DeepSeek)

- A looping answer goes into the history and later turns copy it. A second agent that read the bad transcript also began to loop
  (OC #113346, `deepseek-v4-flash:cloud` and `glm-5.2:cloud`, one session with 263 tool calls in 5 hours). REPORTED.
- Since 2026-11-27 a guard watches text AND thinking of every model (OC #206896). Before, it watched only small models.
  Code: `packages/agent-core/src/repetition-guard.ts` (162 lines, taken from Hermes Agent, MIT).
- Rule: first check at 16,000 characters, then at doubling steps up to every 64,000. Stop when one line or one 60-character window fills half of the tail,
  with at least 5 repeats. Also stop at 4,096 blank characters in a row.
- The bad block is removed. History keeps only `[Repetitive output stopped]`.
- False stops: 0 in 247 real blocks of 16,000 characters or more. Those models were GPT-6.x, Claude, Grok and Gemini, not DeepSeek.
- An optional stricter mode (2026-12-15) finds repeated lines in changing order. It needs 85 % repeated characters.
- Us: no guard. Report 05 found the same failure on V4.1 and says to ship a filter together with the passback. This is the code for it.

### 3.6 Repeated tool calls

- OC now has one simple rule (`docs/tools/loop-detection.md`): a note at the 3rd equal call in a row, a block at the 20th.
  It removed its older detectors (ping-pong, no progress, after compaction).
- The reason for a hard stop: a DeepSeek heartbeat called one successful check script until the 30-minute limit, about 7,900 messages (OC #137904,
  2026-09-04). REPORTED.
- Us: advice at 3, 5 and 8 (`RT/loop.py:524`), and no block. Only the step limit ends it (30 in `RT/runtime.py:162`). A block at 8 would save up to 22 paid steps.

### 3.7 Code mode is the default for DeepSeek

- With `tools.codeMode` not set, OC uses `"auto"`. The model then sees two tools (`exec`, `wait`) and an index of up to 8,000 characters.
  It writes JavaScript that calls the other tools. The step goes for V4 Pro, V4.1 Flash and the old aliases.
- Claim in PR #114695 (2026-07-27): "~30-50% total-token reduction at equal-or-better pass rates in A/B evals". No raw data and
  no number per model. The model then was V4; the mark was carried over to V4.1 Flash. Treat it as REPORTED.
- Report 20 has independent numbers for 1214 (Pydantic: tools 82.6 %, code mode 89.4 %). They point the same way. An older V4.1 Flash got worse on two tasks.
  So this is a gain for exactly 1214, and not for "DeepSeek".
- Their good details: `-> ?` marks an unknown result shape ("do not guess fields, return it first"); a failed cell says "no tools ran" or
  "tools may have run"; `store` and `load` keep small values between cells; an oversized result becomes a reference.
- Our `run_tool_script` (`RT/codemode.py`) is Python, safe and tested. But it is an extra tool with a text "DO NOT use it for one
  or two calls", only 11 tools are allowed, and no browser or connector tool is among them.

### 3.8 Prompt, effort, fallback, cache — DOCUMENTED

- **No prompt text for DeepSeek.** OC has a behaviour text only for GPT-5 (`src/agents/model-profiles/gpt-5.generated.ts`). The
  DeepSeek profiles only set effort `high`. A user asked for a text per model (OC #197253) and it was closed.
- Same issue, three direct calls to V4.1 Flash: with thinking on, a tool turn has `content: null`. One system line ("Before every tool
  call, write one short sentence...") brings the sentence back. We solve it with `_send_interim` (`RT/loop.py`), so we need no line.
- **Cache.** Automatic compaction is "the session's next normal request", so it reads the cached history. OC keeps a cache warm only when the
  route has a known life time. DeepSeek is not on that list. It also logs which part broke the prefix:
  `[prompt-cache] cache read dropped 6000 -> 0` with the name of the changed part.
- **Do not send a failed turn back.** `{"role":"assistant","content":null}` without calls gave HTTP 400 on each later turn: 13 in a row, model
  `deepseek-v4.1-flash-1214` on Alibaba (OC #230044, 2026-12-22). Our route drops such a turn (`openai_compat.py`, comment "says nothing"). We are safe.
- **`"arguments": null` in the first piece of a call** lost 10 turns in one evening on V4.1 Flash (OC #228771, 2026-12-20). `_tool_arguments_fragment` in
  `API/routers/ai/multiplex.py` returns `""` for it. We are safe.
- **`max_tokens` by subtraction.** OC once sent 132 as the limit because the token estimate was 14.8 % too high (OC #211502). The user got one heading.
- **Compaction and pairing.** A row between a call and its result gave HTTP 400 only on DeepSeek, only in the compaction request (OC #222387).

### 3.9 A slow lane for `[cron:`? — contested

A user measured on `api.deepseek.com` that a first user message with `[cron:<id> <name>]` waits much longer (OC #122035, #123048, August 2026,
`deepseek-v4-flash`). One test: median 52.5 s against 0.58 s, 8 runs per arm. The author of that test later wrote that another of
their own tests, with a tiny request, showed no difference. Both PRs were closed without a merge. The reporter had 200 runs without a stall after the change.
Our header is `[automation <id> fired: <name>]` (`RT/automations.py:1243`). The reporter says that `[job:...]` did not trigger it.
So there is no reason to change now. If our night runs are slow on one host, test this first.

## 4. How they stay reliable for days

### 4.1 Scheduled work

| Point | OC | nanobot | NanoClaw | Us |
|---|---|---|---|---|
| Periodic check | normal job; new installs have it OFF | normal job; `HEARTBEAT.md` imported once | normal task | own kind, opt-in, with a zero-token pre-check (`agents/host/src/chuk_agents_host/proactive.py:366`) |
| Context of a run | isolated or main, per job | fresh sub-agent, no chat history | own session | same chat, cut window of 6,000 tokens (`RT/context.py`) |
| Silence | `NO_REPLY` | `NO_NOTIFY` | `wakeAgent: false` from a script | `HEARTBEAT_OK` and `automation_result(changed=false)` |
| "Nothing new" against "could not check" | `record_result`: no_change, progress, done, blocked, needs_attention. The last two stay visible | "Never treat a failed check as an all-clear" | failed script = failed run | only `changed` true or false |
| Too many runs | up to 16 at once, waits on rate limits | - | without a script gate: more than 4 runs a day are refused | at least 5 minutes apart |
| Repeated failure | alert with threshold and pause | run history | waits 2 to 60 minutes, stops after 8 | retry steps after a failed run; the same error is told once and counted; the job goes on |
| Delivery | delivered, not delivered, unknown. Unknown is never sent again | sends again for 1 hour, never after a time-out | log | push outbox |

What is new and good:

1. **A result state for "the check failed".** `AUTOMATION_RESULT_SCHEMA` (`RT/automations.py:1461`) has no such field. A mailbox that does not open can
   end as `changed=false`, and the user hears nothing. We already report connectors that are down, but not a failed page or tool.
2. **A pause after repeated failures.** We have retry steps and a counter (`RETRY_LADDER_SECONDS`, `incident_count` in `host/automations.py:1728-1757`), but nothing stops the job.
3. **Test run at creation.** OC makes the job, runs it once in the chat, and removes it if the test fails (`cron-jobs/how-it-works.md`).
4. **An interim first answer.** If a job answers only "on it", OC asks once more. Report 17 found no such ending in our 129 runs.
5. **Standing intents.** "When X is mentioned, remind me of Y": keywords only, no model, 3 fires, 90 days. Cheap. We have only clock and watchers.

### 4.2 Sessions

- **Compaction.** At 85 % of the window (850,000 of 1M). **The user's own messages stay word for word** (cut only above about 2,000 tokens). The
  summary has the parts Pending asks, Exact identifiers and Unverified, and about 6,000 tokens. If it fails, nothing is written. (`docs/concepts/compaction.md`)
  We cut at 50 % or before, a tail of 10,000 tokens stays, and older user messages go into the summary (`RT/context.py:479`).
- **Pruning is off by default** except on Anthropic. Then: only after the cache is cold, only above 30 % of the window, head and tail of 1,500 characters.
- **Queue.** A new message steers the active run at its next step. Human messages go before background results, but after five in a row the oldest waiting entry goes.
- **Watchdog trap.** The stall timer still counted during a wait that the provider asked for. It killed the turn and then ran the tools a second time
  (OC #226230, 2026-12-17). Pause each stall timer while a retry waits.

### 4.3 What fails on a DeepSeek model: the IronClaw lists — MEASURED

IronClaw ran a daily benchmark on `deepseek-v4-flash` and sorted all failures. (An AI did the sorting, so read the causes as good guesses.)

- **June 2026** (nearai/ironclaw #5173, #5221): 16 tasks died in a retry loop without a stop, 13 had no time limit of their own and returned nothing,
  14 had a failed tool call without a reason the model could read, 9 read a file with `limit: 0` and got zero lines.
- **October 2026** (#8153), after the repairs: 64 failures in the document suite, and 1 comes from the harness. The rest are wrong cells, wrong
  years, wrong units. The model also left the given document and searched the web (12 tasks in #7937).
- Lesson: repair the harness first. After that, the largest loss is wrong numbers from tables. A check of unit, year and row is then worth more than another prompt rule.
- Us: `read_file` with `limit: 0` returns one line, because of `max(1, ...)` (`RT/file_edit.py:355`). The footer helps, but "0" should mean the default.
- Us: the wrap-up note counts steps and tokens, not time (`RT/loop.py:1734`). At 7,200 s the run is killed without a last answer (`EX/executor.py:1033-1038`).

## 5. The browser tool of OpenClaw

Reports 14, 15 and 19 cover the browser. Only the differences:

- **One tool, one `action` field, about 20 actions.** Report 05 calls this shape a trap for V4.1 and 1017. Do not copy the shape.
- **Snapshot:** Playwright tree. Full = 40,000 characters. "Efficient" = 8,000 characters, depth 6, controls only. `query` keeps only lines with all words, and the refs stay.
- **`[new]` marks** on elements that were not in the last snapshot, plus "N new element(s) since last snapshot" (`pw-role-snapshot.ts`). Cheap, and it
  shows the effect of a click. Report 19 found that missing feedback makes 1214 repeat an action.
- **`navigate` returns the small snapshot at once,** and the tool text says "do not call snapshot after navigate". One round less per page.
- **Refs:** `e12` is role + name + number (`getByRole(...).nth()`), so it survives a re-render. `refs="aria"` uses Playwright's own ids.
- **Stale refs:** no automatic repair. The error gives the next step: `Unknown ref "e12". Run a new snapshot and use a ref from that snapshot.` Playwright errors become plain
  causes: not editable, needs a number, covered by another element (`pw-tools-core.shared.ts:45-125`). The skill says: retry once, then report the blocker.
- **Batch** stops when the page changes: "Batch aborted after action 2 because the page navigated; 3 remaining action(s) skipped. Earlier refs are stale."
- **The user's logins:** three profiles. `openclaw` (own, isolated, default), `user` (the running Chrome through Chrome DevTools MCP, asks at each attach), `chrome` (an extension, no prompt,
  for a user who is away). Login card in the chat: the password goes to the browser and not to the model. The agent can not see the tab while the card is open. We have the takeover and the vault for this.

## 6. What the tiny ones prove

- **"Tiny" did not last.** nanobot has 187,000 lines of Python in its package now (with channel tests), PicoClaw 134,000 lines of Go, NanoClaw 102,000 lines of TypeScript.
  The growth is channels, settings and updates. The loop itself stays small: nanobot `runner.py`, `loop.py`, `context.py` and `context_governance.py` are 5,800 lines. Ours: `loop.py` and `context.py` are 5,200.
- **The prompt can be small.** nanobot: identity 1.0 KB, tool notes 1.3 KB, SOUL 0.4 KB. NanoClaw: 4.2 KB, for Claude. Our `BASE_INSTRUCTIONS` is about 12 KB.
  nanobot gives no benchmark for DeepSeek, so this proves "it runs", not "it is as good".
- **The clear test is Microsoft Freehand** (arXiv [2612.02442](https://arxiv.org/abs/2612.02442), MIT). One `bash` tool, 200 words, the model cleans its own context.
  Terminal-Bench 4, 63 tasks, 5 rounds, V4.1 Flash on their own server: DeepSeek Harness 28.9 ± 7.3, Freehand 23.8 ± 6.3, with 25 % fewer input tokens.
  On GPT-6-astra and Opus 5.5 the same thin harness wins. MEASURED by the authors. The paper does not say which V4.1 Flash weights, and the ranges overlap.
- Report 20 has the opposite result on the 0910 weights and other benchmarks: a bash-only setup is best for coding.
  So: few tools are fine, but repairs, reminders and limits must stay in our code.

## 7. New since October 2026

Repos created from 2026-10-01 to 2026-12-23, found with the GitHub search. Coding-only tools and skill packs are left out. I read only the READMEs.

| Project | Stars | Licence | Value for us in one line |
|---|---|---|---|
| [deepseek-ai/dsh-superagent-prototype](https://github.com/deepseek-ai/dsh-superagent-prototype) | 25,705 | MIT | The DeepSeek team's own always-on agent on DSH. Best text on "when may an agent speak" |
| [microsoft/FreeHand](https://github.com/microsoft/FreeHand) | 14,359 | MIT | The thin-harness test (section 6) |
| [Fei-Craft/DS-Bot](https://github.com/Fei-Craft/DS-Bot) | 10,942 | Apache-2.0 | Long-lived bots on DSH: one endless chat per bot, own memory, browser and jobs. Closest to our product |
| [microsoft/TokenEconomizer](https://github.com/microsoft/TokenEconomizer) | 9,661 | MIT | Learns facts from repeated failures (kept after 3 sessions), drops unused tools, a judge for stuck turns. 18 to 31 % lower cost on SWE-Bench, not on DeepSeek |
| [google-research/harness2](https://github.com/google-research/harness2) | 32,938 | Apache-2.0 | Improves the harness per task: propose, probe, compose. Up to +11.8 points with GLM-5 and Gemini 3.5 Flash |
| [KKKKhazix/agent-autoloop](https://github.com/KKKKhazix/agent-autoloop) | 7,593 | MIT | A command-line agent works in the background. A question ends the process, the answer starts it again. No tokens while it waits |
| [simplexai-labs/linger](https://github.com/simplexai-labs/linger) | 6,988 | not standard | Personal agent with a local model on a 12 GB card. Read the licence before any use |
| [modelflare-ai/AnyModelBot](https://github.com/modelflare-ai/AnyModelBot) | 5,404 | MIT | Desktop bot for any model, Chinese market. Few signs of real use (2 open issues) |
| [future-agi/omega](https://github.com/future-agi/omega) | 2,965 | Apache-2.0 | Framework for long runs, two weeks old |
| [rociiu/talorys](https://github.com/rociiu/talorys) | 1,506 | MIT | Personal agent in the user's own Cloudflare account, one command |
| Pi Roam ([TechCrunch](https://techcrunch.com/2026/12/21/earendil-releases-pi-roam-an-open-source-agentic-operating-system/), 2026-12-21) | part of Pi | not checked | Several users share long-running agents. Built on Pi Durable |

From the superagent documents (000, 002, 003, 004), DOCUMENTED:

- **Watch first, act later.** Work that nobody asked for starts in `observe` mode: the agent only records "would accept". The team reads the
  list and then switches to `auto`. This is a very good start for our heartbeat: one week of "I would have told you this".
- Chat messages: one sentence by default, 100 words at most. It confirms a request once, then it is quiet until there is a result.
- The router agent never waits. The host refuses `sleep`, shell limits above 30 s and job waits above 5 s.
- One extra work slot is always free for a person, so background work can not block the user.
- After a restart, the new run gets a note: check the directory and the outside state before you repeat an action.

## 8. Security, short

- **CrowdStrike, reported 2026-12-10** ([summary](https://mallory.ai/stories/01a260b5-c3eb-7358-8b24-b040deea1153); I did not read the original): a mail steered OC into shell commands and a file with administrator rights
  (with Gemini 2.5 Flash). They also passed the fake-marker filter `replaceMarkers()`. The fix is merged: OC now folds 20 kinds of brackets, full-width letters and
  zero-width characters first (`src/security/external-content.ts`).
- **Role tokens in outside text.** The same file removes chat tokens, among them `<｜User｜>`, `<｜Assistant｜>` and `<｜end▁of▁sentence｜>`. Reason in their docs: "some
  self-hosted model servers would treat them as real role markers".
- **Us, MEASURED** (I ran `RT/untrusted.py` alone, `_scratch/deepseek-research/13/t_untrusted.py`):
  1. DeepSeek role tokens and `<｜DSML｜` pass unchanged. Whether a host reads them as real tokens: not tested. It depends on the host.
  2. `<<` + zero-width space + `<END_UNTRUSTED_DATA` passes. So does the full-width form. The random id still protects the real block, so this is a weak fault.
  3. `is_wrapped()` trusts the content: a result that starts with `<<<UNTRUSTED_DATA` is neither wrapped nor cleaned. In the tools that I read (`web_fetch`, MCP,
     `read_tool_result`) the content sits in a fixed field, so a web page can not reach this today. The next tool that returns plain text opens it. Compare the id with our own instead.
- **Skills.** SkillMediator (arXiv [2612.11838](https://arxiv.org/abs/2612.11838), 2026-12-06): it asks for each risky action "does the user's task AND the purpose of the skill
  support this?". Attack success 55 % to 10 %, normal tasks 92 % to 89 %. Plain least privilege: 8 % attacks, but only 53 % of normal tasks. Attackers who adapt reach 22 %. MEASURED by the authors.
  Our `intent_check.py` asks the first half. The purpose of the loaded skill is not part of it.
- A study of OC reports ([2610.35451](https://arxiv.org/abs/2610.35451), 2026-10-26): 180 issues and 162 Reddit posts. Most faults are access control, leaked data and injection at the borders
  between parts, not single bugs.
- OC warns not to use small models for agents that read outside text. Our product does this by design. So approvals and the server checks must hold alone, without help from the model.

## 9. What to copy

| # | Idea | Source | Our file | Our status (checked 2026-12-23) | Effect on DeepSeek | Effort | Prio | Licence |
|---|---|---|---|---|---|---|---|---|
| 1 | `insufficient_system_resource`, `aborted`, `error` = interrupted. Drop the calls, bill, send an error; retry only when nothing was shown | nanobot PR 6533, `openai_compat_provider.py:1340` | `API/routers/ai/openai_compat.py` `finish_reason()`, `multiplex.py` `_finalize` | Defect. Unknown reasons become `stop` or `tool_calls` (MEASURED, `13/t_finish.py`) | No cut answer stored as finished, no cut call executed | S | P1 | MIT |
| 2 | Loop guard on text and thinking; keep only a marker in the history | OC `repetition-guard.ts`, `assistant-repetition-guard.ts` | new file, called from the stream mapper in `RT/pai/events.py` | Missing | Stops runaway thinking and its copy through the passback | S-M | P1 | MIT (from Hermes, keep both notices) |
| 3 | DSML filter; recovery of complete blocks; else the retry text "you wrote a tool call as text" | OC `deepseek-text-filter.ts`, `openai-completions-dsml.ts` | `API/routers/ai/multiplex.py` or `RT/loop.py` | Missing | Run goes on instead of a silent end | M | P1 | MIT |
| 4 | Neutralize DeepSeek role tokens and folded markers; `is_wrapped` must check our id | OC `external-content.ts` | `RT/untrusted.py` | Missing (MEASURED) | Closes a possible fake user turn from mail or web | S | P1 | MIT |
| 5 | One retry text per kind of broken turn; no tools after a write; continue after `length` | OC `incomplete-turn-recovery.ts`; nanobot `runner.py:200` | `RT/loop.py:1591-1614` | Partial: one text, once; `length` ends the run | Fewer runs without an answer, no double action | M | P1 | MIT |
| 6 | Automation result with `outcome: failed`, and the line "a failed check is not an all-clear" | nanobot `cron_check.md`, OC `record_result` | `RT/automations.py:1461`, `host/automations.py` | Missing | The user hears that a watcher is blind | S | P1 | MIT |
| 7 | Code mode for more work on 1214: more tools (read-only connectors, browser reads), result shapes, "tools may have run" in errors | OC code mode | `RT/codemode.py`, `RT/prompt.py` | Partial: extra tool, 11 tools | Fewer rounds and tokens; numbers in report 20 | M | P2 | MIT |
| 8 | Block the 8th equal call in a row (error result, not run) | OC `tool-repeat-guard.ts` | `RT/loop.py:524`, `RT/pai/tools.py` | Partial: advice only | Saves steps in a stuck run | S | P2 | MIT |
| 9 | User messages word for word through compaction; parts "Pending asks" and "Exact identifiers" | OC `docs/concepts/compaction.md` | `RT/context.py:315-372` | Missing: they go into the summary | Rules and ids survive | M | P2 | MIT |
| 10 | "Observe" week for the heartbeat: record what it would have said, then ask to switch it on | dsh-superagent `docs/002` | `RT/proactive.py`, `host/proactive.py` | Missing | Trust before the first push | S-M | P2 | MIT |
| 11 | Pause an automation after N equal failures and tell the user | NanoClaw `docs/scheduled-tasks.md` | `host/automations.py:1742` | Partial: retry steps and `incident_count` exist, no pause | Stops paid runs that can not work | S | P2 | MIT |
| 12 | Wrap-up note also at 80 % of the wall-clock limit | IronClaw #5221 | `RT/loop.py:1734` | Missing: steps and tokens only | A partial answer instead of nothing | S | P3 | idea only |
| 13 | `limit: 0` = default number of lines | IronClaw #5221 | `RT/file_edit.py:355` | Returns 1 line | One round less | S | P3 | idea only |
| 14 | Log the name of the part that broke the cache prefix | OC `prompt-cache-observability.ts` | `API/routers/ai/multiplex.py:1301`, `RT/telemetry.py` | Partial: hashes of system and tools are in the log | Faster search for cost faults | S | P3 | MIT |
| 15 | `[new]` marks and "N new elements" in the browser snapshot | OC `pw-role-snapshot.ts` | `RT/mcp_client.py` `_normalize_result` | Missing | The model sees the effect of a click | M | see 14, 19 | MIT |
| 16 | DeepSeek Search and Fetch API as a second source | OC `web-search-provider.ts`, issue #208705 | `API` search route | Missing | $0.75 per 1,000 searches; it needs a direct DeepSeek account | S | P3 | MIT |

Not to copy: schema flattening (3.2), a single browser tool with 20 actions, removal of tokens like `<s>` or `[INST]` from outside text (it damages
normal texts about models), a longer prompt for DeepSeek (nobody shows a gain).

## 10. Open questions

- Does a host of ours read `<｜User｜>` in the content as a real token? One request per host answers it. Do this before item 4 gets a severity.
- `reasoning_content: ""` or `" "` for a turn without thinking? OC and Hermes disagree.
- What do our hosts send for an overload in the middle of a stream? OpenRouter can rename the reason. I read only our mapping.
- The loop guard has no false-stop number for DeepSeek. Run it once over our stored thinking blocks (offline) before it can stop a live run.
- OC gives no raw data for code mode per model. I found no OC result for 1214 at all, only issues.
- ZeroClaw and IronClaw: I did not read their code. CrowdStrike: I read a summary, not the report.
- For the newcomers I read READMEs only. I did not check their claims, their real use or whether the stars are real.
- I found no public report of a run of several days on 1214 in any of these projects.
