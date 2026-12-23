# DeepSeek harness research, 2026-12-23 (CHAT-424)

Question: what is the best harness for DeepSeek V4.1 Flash 1214, our default
model for Agents, and what can we take from other harnesses? 20 reports. Each
one marks its claims as MEASURED, DOCUMENTED, REPORTED or GUESS.

## The short answer

1. 1214 is the newest DeepSeek model. Its gains are parallel tool calls and
   computer use.
2. No complete harness wins with DeepSeek on every board. Details win: the
   reasoning goes back, tool results are not cut too early, edits are small,
   errors name the next step.
3. Most of what cost us success was our own fault, not the model. See below.
4. Cached input costs 1/50 at DeepSeek's prices. Judge a change by cache
   misses, output tokens and rounds, not by the sum of tokens.

## Defects that we found in our own code

State on 2026-12-23, 22:15. The owner stopped the build work: this item was
research. "Unfinished" = changes lie uncommitted in the shared working tree,
not reviewed and not tested together. Do not ship them as they are.

| Defect | Report | State |
|---|---|---|
| The API dropped `reasoning_content`, so DeepSeek lost its plan between tool calls | 01, 02, 03, 16 | FIXED, live: api_server `de6beed` |
| An answer that the host gave up on counted as finished | 13 | FIXED, live: api_server `de6beed` |
| Agent requests had no conversation key (cache lost in 97 of 1068 calls) | 16, 17 | API ready (`63f9c30`), runtime part unfinished |
| Object fields without a schema came back empty (44 of 45 `dashboard` calls); errors did not name the next step | 16, 17, 18 | FIXED in the runtime, needs a host update |
| Scripts could not read connectors or run calls together | 09, 20 | FIXED in the runtime, needs a host update |
| The Agents host runs 1017, never 1214 | 17 | unfinished (`backend.py`, `schema.py`) |
| `read_file` loses the middle of long files; then a full write deletes it | 16 | unfinished |
| Broken JSON runs a hidden tool with `{}` | 16 | unfinished |
| `apply_patch` loses edits, changes indentation and line ends, all with "ok" | 09, 19 | unfinished |
| Saved logins can not be filled (`ref` is now `target`) | 14 | unfinished |
| The model can not find the browser tools and sees 6 to 39 % of a page | 14, 16 | unfinished |
| Context summaries are cut at 512 tokens or refused at 1 MB | 17 | unfinished, own tests green |
| Subagents run on the host default model and send no reasoning back | 16 | unfinished, own tests green |
| Tokens of subagents do not count for the budget and the monthly cap | found while building | OPEN |
| The normal chat sends DeepSeek no plain reasoning back | 03 | unfinished (CHAT-430) |
| Standard chain: Relace is gone, Morph keeps content up to 30 days | 03 | OPEN (CHAT-431) |

A local copy of the unfinished changes is in
`_scratch/deepseek-research/unfinished/` (not in git).

## What to build, in this order

1. Data loss: `read_file` and the write guard, broken JSON, `apply_patch`.
2. Money: subagent tokens in the cap; the host order by real run cost.
3. 1214 as the default for the main model. Keep 1017 for short side jobs
   without thinking: 1214 breaks very short prompts there (report 05).
4. Browser: saved logins, tools as one group, page outline, result of an action.
5. Long tasks: summary, the user's own words, no early fold, leak and loop guard.
6. A task set with checks in code. Without it nobody can prove a gain on 1214.

## Reports

| No. | Topic |
|---|---|
| [01](01_deepseek_official.md) | DeepSeek's own docs: model, prices, tools, cache |
| [02](02_tool_call_format.md) | The tool-call text below the JSON, leaks and parser faults |
| [03](03_hosts.md) | Hosts for 1214: price, errors, cache, data policy |
| [04](04_benchmarks.md) | Benchmarks and what the harness changes |
| [05](05_field_reports.md) | Failure modes from practice, with fixes |
| [06](06_deepseek_harness_model_side.md) | DeepSeek's own harness: prompts and tool schemas |
| [07](07_deepseek_harness_news.md) | DeepSeek's own harness: news, browser, computer use |
| [08](08_hermes_agent.md) | Hermes Agent |
| [09](09_codex_cli.md) | Codex CLI |
| [10](10_opencode_crush_pi.md) | opencode, Crush, pi |
| [11](11_openhands_swe_agent_goose_letta.md) | OpenHands, SWE-agent, goose, Letta Code |
| [12](12_editor_and_vendor_harnesses.md) | Cline, Roo, Kilo, Aider, Qwen Code, Kimi, ZCode, MiniMax |
| [13](13_openclaw_and_personal_agents.md) | OpenClaw and other personal agents |
| [14](14_browser_frameworks.md) | Browser agents, design for our browser tools |
| [15](15_browser_evidence.md) | Browser benchmarks, vision, cost |
| [16](16_our_harness_audit.md) | Audit of our own harness |
| [17](17_our_run_statistics.md) | Statistics of our own runs (counts only) |
| [18](18_live_tool_call_tests.md) | Live tests on 1214: tools, schemas, effort, errors |
| [19](19_live_browser_and_edit_tests.md) | Live tests on 1214: page formats, edit formats |
| [20](20_context_and_long_tasks.md) | Context, cache prices, long tasks |

Where two reports differ, the newer measurement on 1214 counts (18, 19). The
status columns show the code at the time of writing.
