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

| Defect | Report | Fix |
|---|---|---|
| The API dropped `reasoning_content`, so DeepSeek lost its plan between tool calls | 01, 02, 03, 16 | api_server `de6beed` |
| The Agents host ran 1017, never 1214 | 17 | default model |
| `read_file` lost the middle of long files; then a full write deleted it | 16 | limit per tool, guard |
| Broken JSON ran a hidden tool with `{}` | 16 | refuse the call |
| `apply_patch` lost edits, changed indentation and line ends, all with "ok" | 09, 19 | patch tool |
| Saved logins could not be filled (`ref` is now `target`) | 14 | vault |
| The model could not find the browser tools and saw 6 to 39 % of a page | 14, 16 | browser tools |
| Context summaries were cut at 512 tokens or refused at 1 MB | 17 | summary |
| Object fields without a schema came back empty (44 of 45 `dashboard` calls) | 17 | full schemas and a test |
| An answer that the host gave up on counted as finished | 13 | api_server `de6beed` |

The open items are in Plane (CHAT-424 and its related items).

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
