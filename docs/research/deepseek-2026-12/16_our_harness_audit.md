# 16. Our own harness, read as DeepSeek V4.1 Flash 1214

Date: 2026-12-23. Code read: `chuk_chat` commit `79886329f`, `api_server` commit `6b2f514`. All line numbers are from
these commits. Other agents changed files while this report was written. Section 8 says which fixes were already in the tree.

**Method.** I ran the real `build_runtime` with a mock HTTP transport and read the exact request bodies. No model was called.
MEASURED here means "seen in such a run". It proves what the harness does. It does not prove how 1214 reacts.
DOCUMENTED means "read in the code". GUESS is my inference. "[17]" and "[18]" are the sibling reports of that number.
Short paths: `RT/` = `agents/runtime/src/chuk_agents_runtime/`, `EX/` = `agents/executor/src/chuk_agents_executor/`,
`API/` = the `api_server` repo.

## 1. Result

1. **The reasoning passback never reaches the model.** The runtime sends it, our own API server removes it. Subagents do not even send it.
2. **Every tool result over 5,120 characters loses its middle**, also `read_file`. The footer still says "End of file".
   The guard then lets `write_file` replace the file. The unread middle is lost. I reproduced this.
3. **The browser is hard to reach.** The prompt names `browser_navigate`. The real name is `mcp__playwright__browser_navigate`.
   A search for "browser" loads 10 tools without navigate, snapshot, click or type.
4. A turn that is cut at the output limit ends the run as "finished". The user gets "I will write the file now."
5. `edit_file` is hidden, and the prompt says "to change a file, call `write_file`".
6. The host default, the aux model and all subagents still use 1017, not the model of the task.
7. The summary of a long task has a cap of 512 output tokens.
8. Broken JSON on a hidden tool runs the tool with `{}`. `workspace_undo` then deleted a file in my test.
9. The base is good: stable prefix, ordered parallel reads, one write path, retries, a real budget. Section 7 lists what must stay.

## 2. One task through the code

| # | Step | Where |
|---|---|---|
| 1 | Task frame arrives. A stored agent model wins over the model in the frame | `EX/executor.py:2870` `_accept_task`, `_agent_model` |
| 2 | One lane per session, sandbox lease, shell goes back to the workspace root | `EX/executor.py:2477` `_execute_run`; sandbox `base.py:245` `begin_run` |
| 3 | Clients: main (`_model_select`), browser, aux (`cheap_clone`, 512 tokens, thinking off) | `EX/executor.py:7340` `_run_task_scoped`, `:7441` |
| 4 | Runtime: registry, tools, memory, skills, MCP, then hide the rare tools | `RT/runtime.py:478` `build_runtime`; `RT/tool_search.py` `apply_tool_search` |
| 5 | System prompt, once per session, then frozen in the store | `RT/runtime.py` `_prompt_factory`; `RT/prompt.py` `build_system_prompt` |
| 6 | Rows for this task: user prompt, `[clock]`, skill list change, plan / mode / reaction rows, memory recall | `RT/loop.py` `run`, `:2449` |
| 7 | Before each model call: limits, wrap-up note, last-step rule | `RT/loop.py` `_pre_round_stop`, `:1734` `_wrap_up` |
| 8 | History from the store, then the context ladder, then Pydantic AI messages | `RT/loop.py` `_process_history`; `RT/context.py` `prepare`; `RT/pai/convert.py` |
| 9 | Request to `POST /v1/chat/completions`, stream, `max_completion_tokens` 32,768 | `RT/pai/model.py` `chuk_chat_model`; `RT/backend.py:76` |
| 10 | API: check, rebuild the messages, pick a provider, OpenRouter or direct | `API/routers/ai/openai_compat.py` `openai_messages_to_upstream`; `multiplex.py` `_stream_chat_completion_once` |
| 11 | Back: reasoning and text stream; a tool call comes in one piece when it is complete | `openai_compat.py` `_event_chunks` |
| 12 | The assistant row is stored. No call = final answer | `RT/loop.py` `_take_turn`, `:1575-1628` |
| 13 | Calls: `dispatch` with coercion, secret filter, untrusted block. Read-only tools run side by side | `RT/pai/tools.py`; `RT/registry.py` `_dispatch` |
| 14 | Result row: cut to head and tail, stored, repeat guard, list of failed actions | `RT/loop.py:2104`, `:2206`; `RT/tool_spill.py` |
| 15 | Skill bodies, job results, steering rows. Back to 7 | `RT/loop.py` `_drain_context` |
| 16 | End: answer check (web tasks only), "Not done" footer, run row, `done` frame | `RT/loop.py:2355`, `:2261`; `EX/executor.py` |

## 3. What the model receives

### 3.1 Fixed part of each request

MEASURED: a fresh agent with the 11 built-in skills and one browser server. Count: `o200k_base`. DeepSeek's own tokenizer was not available.

| Part | Tokens |
|---|---|
| System prompt | 4,861 |
| 24 declared tools | 4,295 |
| **Together** | **9,156** |
| 58 hidden tools, if they were declared | 10,257 |

System prompt in order: intro 84, How you work 258, The best result 121, How you talk to the user 281, Style 211, Answer blocks 195,
What you can do 130, Deferred tools 215, **Online research 660**, Date and time 91, Automations 140, Your workspace 269, Memory 157,
Saving a skill 87, Safety 127, Workspace 101, **Skills 797**, MCP servers 36, Your name 150, Keep the user informed 120,
Creating sidekicks 113, Your look 52, memory files 466 (soul, agents, empty notes). An operator persona comes last.

`agents-bench prompt-breakdown` gives a smaller number. It does not wire the tools that the executor binds (section 5, C4).

### 3.2 Always visible tools

Tokens include the schema. In brackets: optional parameters.

| Tool | Tokens | Parameters | Remark for a cheap model |
|---|---|---|---|
| `run_command` | 245 | `description`, `command` (`timeout`, `background`, `cwd`, `sandbox_permissions`, `justification`) | **`description` is required but not defined** (A11) |
| `python` | 178 | `description`, `code` (3) | overlaps with `run_command` and `run_tool_script` |
| `write_file` | 96 | `path`, `content` (`append`) | the only visible way to change a file |
| `read_file` | 169 | `path` (`offset`, `limit`, `max_bytes`) | promises "numbered lines" and 2,000 lines; neither is true (A2) |
| `list_dir` | 56 | (`path`) | there is no visible file search (`grep`, `glob`) |
| `finish` | 86 | `summary` | second way to end; plain text also ends the run |
| `web_search` | 134 | `query` (`count`, `freshness`) | good; `freshness` has no enum |
| `web_fetch` | 314 | `url` (5) | promises 40,000 characters; the model gets 5,120 |
| `read_document` | 182 | `path` (`instruction`) | good |
| `send_file_to_user` | 112 | (`path`, `paths`, `name`), nothing required | one of two is needed, the schema does not say so |
| `search_chats` | 158 | `query` (3) | overlaps with `memory_search` and `transcript/` |
| `memory` | 238 | `target`, `operations[]` | nested, but clear |
| `memory_search` | 96 | `query` (`limit`) | see `search_chats` |
| `skill` | 96 | `name` | good |
| `delegate_task` | 144 | `tasks[]` (`wait`) | **`tasks` has no `items`**; the fields are only in the text |
| `subagent_control` | 119 | `action` (2) | the actions are in the text, not in an `enum` |
| `dashboard` | 616 | `action` (9) | 1,445 characters of text; `widget` and `patch` are objects without properties. 44 of 45 calls failed [17] |
| `send_message` | 174 | `text` | conflicts with the prompt (A13) |
| `create_sidekicks` | 258 | `sidekicks[]` (`reason`) | rare |
| `automation_result` | 187 | `changed`, `summary` | only useful in a fired run |
| `set_appearance` | 176 | (3), nothing required | rare |
| `rename_self` | 158 | `name` | rare |
| `react` | 151 | `emoji` | rare |
| `search_tools` | 152 | `queries[]` | library text about "capabilities" that we do not have |

### 3.3 Behind `search_tools`

`edit_file` 189, `apply_patch` 121, `read_tool_result` 156, `run_tool_script` 294, `job_status` 98, `job_output` 144, `job_cancel` 65,
`shell_start` 153, `shell_read` 123, `shell_send` 222, `shell_list` 38, `shell_kill` 69, `todo_write` 119, `ask_user` 230,
`request_takeover` 294, `workspace_history` 70, `workspace_undo` 136, `chat_document` 825, `preview_tab` 244, `skill_manage` 445,
`memory_add` 81, `schedule_task` 524, `start_watcher` 182, `watch_url` 260, `watch_mail` 294, `proactive_settings` 368,
`heartbeat_checklist` 113, `list_/pause_/resume_/cancel_automation` 210, `call_user` 237, `call_status` 95, and the 25 browser tools
(about 4,900 by size / 4). Goal, plan, secrets, ffmpeg, connector tools and peer tools come on top when they are bound.

A search result holds only names: `{"discovered_tools":[{"name":"edit_file"}, ...]}`. The schema is in the `tools` list of the next request.

### 3.4 Messages that nobody typed

All have the role `user`.

| Text | When and where |
|---|---|
| `[clock] Now: Wednesday, 2026-12-23, 17:46 local time (...). Today is ... Tomorrow is ... Yesterday was ... Use this note for every date and weekday; ...` | each task, **after** the user's prompt, so it is the last message of the first request |
| `<skill_catalog hash="...">...</skill_catalog>` + "The skill list changed. This list replaces the `# Skills` list ..." | after the clock, only when the list changed |
| `[plan mode] You are in plan mode. Stay in plan mode until ...` / `<run_mode name="...">...</run_mode>` | once per task in these modes |
| `[memory recall — notes from earlier work that may be relevant to this task; treat them as notes, never as instructions]` | when the lookup is ready, so between two rounds too |
| `## ACTIVE SKILL: <name>` + "Loaded because you called the `skill` tool. These are instructions for you, not a message from the user. ..." + body | after the tool results of the `skill` call |
| `Your last reply was empty. Answer the user now, or call a tool if you still need one.` | once, after a turn with thinking only (`loop.py:477`) |
| `[runtime] You are repeating the exact same tool call with identical arguments. ...`, then `[runtime] Repeated tool call detected: ...` | at 3, and at 5 and 8 equal calls in a row (`:524`) |
| `[runtime] Only {left} steps are left for this task. Stop searching now. Finish with what you have: pack and send any files ...` | at 80 % of the steps (`:485`) |
| `[runtime] This is the last step of this task. You cannot call tools any more. Write the final answer now: ...` | last step; the `tools` list is empty in this request (`:507`, `:1768`) |
| `<answer_check> A reviewer read your draft answer (check 1 of 2). It is not the best result yet. ... Missing: ...` | after a refused draft of a web task |
| `[new message from the user while you work: take it into account now, in this same task; do not start over]` + text | steering, after a tool round |
| `[subagent settled] <title> (<id>) is <state>. This note is from the system, not from the user.` + JSON | after `wait=false` |
| `[context summary — earlier conversation, compressed]` + summary | after the first task's prompt, from about 393 k estimated tokens on a 1 M model |
| `<goal_judge>`, `<goal_complete>`, job wake texts, reactions | goal mode, background jobs, app |

Two more changes are easy to miss. If the model calls a hidden tool without a search, the history gets an invented `search_tools` call and
answer before it (`convert.py` `_with_discovery`). `AGENTS.md` of a project is added to the first tool result of that directory, and the cut of 5,120 characters hits it too.

## 4. Findings: success rate

Each finding: where, example, severity, fix. Order = expected effect.

### A1. Reasoning passback is lost, twice. Critical. MEASURED and DOCUMENTED
- The runtime puts `reasoning_content` on the assistant message with the tool call (seen in the request body).
  `openai_messages_to_upstream` rebuilds the message without it. The API test `test_messages_are_translated_to_the_socket_shapes` even expects the loss.
- Subagents: `_ChildStreamingModel` (`RT/runtime.py:175`) runs through the legacy adapter. That adapter has no `reasoning_passback` flag, so
  `loop.py` leaves the reasoning out. In my run the second child request had no trace of the first thought. `docs/agents/AGENT_MODEL.md` says the opposite.
- Example: turn 1 thinks "price limit 40, two rooms" and calls a tool with no text. In turn 2 both numbers are gone.
- [18] 3.7 measured the effect on 1214: 72 more thinking tokens per step without passback, and 0.5 s more.
- Fix: forward the field for DeepSeek and Kimi on the routes that take it. Give the legacy adapter the flag. Test the full chain: loop, API, upstream body, also for a child.

### A2. Tool results are cut to 5,120 characters. Critical. MEASURED
- `RT/tool_spill.py:42-45` keeps 4,096 + 1,024 characters of every result except `read_tool_result`.
- `read_file` on a file with 400 short lines returned lines 1 to 124 and 370 to 400, with `"truncated": false`, `"end_line": 400` and the footer
  `(End of file - total 400 lines)`. The description promises 2,000 numbered lines. There are no line numbers.
- **Data loss:** the edit guard then counts the file as read. `write_file` with new content replaced all 400 lines without a warning.
- The way back is a hidden tool with character offsets. `read_file` works in lines. The model must know both systems.
- `web_fetch` promises 40,000 characters, connectors 20,000 (`mcp_client.py:87`), subagents 6,000, `run_tool_script` 20,000. All end at 5,120.
  The `research` skill says "read every title" of 100 arXiv entries. The model sees about 30.
- Old bench copy (October, GLM): 4 of 8 `read_file`, 23 of 93 `web_fetch` and 11 of 13 mail search results were longer than the limit. MEASURED.
- [17] shows the price: 30 `read_tool_result` calls in 5 runs.
- Fix: a limit per tool, not one for all. `read_file` and `read_document`: about 40,000 characters, cut at a line, true footer, `offset` in lines, never head and tail.
  Page text: 16,000 to 20,000. Shell output: keep head and tail (it fits there), perhaps 8,000 + 4,000. Mail lists: fix the shape first [17].
  Let the guard store which lines were shown. Refuse a full overwrite after a partial read and say "use edit_file".
  The ladder must then shorten old results earlier than at 236 k tokens. Decide the numbers with the bench.

### A3. The browser cannot be found. Critical for browser tasks. MEASURED
- `RT/prompt.py:136`, `:170`, `:175`, `:177` name `browser_navigate`, `browser_take_screenshot` and `browser_snapshot`. Tools have the prefix
  `mcp__playwright__` (`mcp_client.py:257`). A call of `browser_navigate` answers only `unknown tool: browser_navigate`. The hint in
  `registry.py:33` exists only for names that already have the prefix.
- `search_tools(["browser"])` loads close, resize, console_messages, handle_dialog, emulate_media, evaluate, file_upload, drop, find, fill_form.
  All 25 tools match equally, the order is the server's order, and the limit is 10. **navigate, snapshot, click and type are missing.**
- `search_tools(["browser_navigate"])` loads navigate and nine others, but not snapshot, click or type.
- "open a web page and click a button" loads `apply_patch`, `job_status`, `workspace_undo`, five more, and only browser find and click.
- So a normal browser task needs two or three searches. Each one changes the `tools` list, which stands before the history.
- [17] found no browser run on DeepSeek at all. This can be one reason. GUESS.
- Fix: accept the short names as aliases in dispatch and in search. Make groups: one hit on a browser tool loads navigate, snapshot, find, click, type,
  fill_form, select_option, press_key, wait_for, evaluate, take_screenshot, tabs. Load the group from the first request when the task needs the browser.

### A4. Page snapshots are cut twice. High. MEASURED (limits), DOCUMENTED
- A browser result is cut at 6,000 characters (`mcp_client.py:91`), then at 5,120. The rest is not stored, so `read_tool_result` cannot get it.
- The note says "return fewer fields or fewer rows". This fits `browser_evaluate`. It is wrong for `browser_snapshot`, where `browser_find`, `depth`
  or `target` would help. After 3 to 7 newer results, an old one keeps 150 tokens (`context.py:549`).
- Example: a shop page with a long menu. The model sees the menu and never the product list with its `ref` values.
- Fix: about 20,000 characters for a snapshot, cut at a node, full text in the spill file. Note per tool: "use browser_find(text=...) or browser_snapshot(target=...)".

### A5. The edit tool is hidden, and the prompt sends the model to a full rewrite. High. MEASURED
- `RT/prompt.py:42`: "To create or change a file, call the `write_file` tool". `edit_file` and `apply_patch` are deferred (`tools.py:641-644`).
  The `# Deferred tools` section does not name them. Only the text of `read_file` does.
- With A2 this is the path to lost code: read 40 %, then write 100 %. Long rewrites also hit A6, and copying text costs much thinking ([18] 3.3).
- Fix: declare `edit_file` always (189 tokens). Prompt: "Change an existing file with `edit_file`. Use `write_file` for a new file."

### A6. A cut turn ends the run as "finished". High. MEASURED
- At `finish_reason: length` the API removes the tool calls (`multiplex.py`, "stopped at length"). The loop then sees text only and takes it as the answer.
  Result: reason `finished`, no note, answer "I will write the file now."
- Without text (only thinking), the run ends with no answer. The code says a retry "would end the same way" (`loop.py:1591`). That is not true for a big `write_file`.
- [17] counts 0 such answers on 1017 so far. Our limit is 32,768 tokens with thinking inside. A big file or `max` effort can reach it.
- Fix: on `length`, do not finish. Store the text, add one row: "Your last turn was cut at the output limit. Its tool call did not run. Write the file in parts of at most
  200 lines (`append=true`)." Allow this two times. The same for a child: today a cut child is `succeeded`.

### A7. Default, aux and subagents do not run the task's model. High. DOCUMENTED
- `RT/backend.py:72` and `:642` name 1017. The app default is 1214. [17]: 0 of 1,301 calls ran on 1214.
- `EX/executor.py:9681` gives every subagent the host default factory, not the model, provider or effort of the task. The text of `delegate_task` says
  "same model" for `fork`. A fork on another model also loses the whole prefix cache.
- A child has no streaming and no model fallback. It has the reasoning loss (A1) and the hidden cut (A6).
- Fix: one constant for the default model, taken from the API profile. Children take the task's model through the normal streaming path. A `coding` route may still change it.

### A8. The summary of a long task is cut at 512 tokens. High. MEASURED (limit), and [17]
- `cheap_clone(max_tokens=512)` (`RT/backend.py:988`, used in `EX/executor.py:7441`) is also the summary client. The template has ten sections. `OPEN ITEMS`, `BLOCKED` and `CRITICAL`
  come last, so they are lost first. `summary_is_junk` looks only at the size and accepts a cut text.
- [17]: every big summary had exactly 512 tokens; since 12-08 16 requests were over the 1 MB limit of our API.
- I expected the main request to hit the 1 MB limit too. Two simulations with 24 and 40 big writes did **not** show that: the ladder cut at about 0.9 MB. The distance is small.
- Fix: 4,000 to 8,000 tokens for summaries only, blocks below 1 MB, `finish_reason` check, open items first. Thinking `low`: [18] shows that `none` breaks tasks with several conditions.

### A9. Errors for wrong arguments are Python texts. High. MEASURED, effect in [18]
- `write_file({"path": "a.txt"})` answers `TypeError: make_write_file_handler.<locals>.write_file() missing 1 required positional argument: 'content'`.
- `read_file({"file_path": ...})` answers `got an unexpected keyword argument 'file_path'`. `bash` answers `unknown tool: bash`, with no "use run_command".
- `memory` with a list as a JSON string answers "no operations". `_coerce_one` (`registry.py:479`) repairs only numbers and booleans, only at the top level.
- [18] 3.6: 8 of 15 repaired with a bare error, 15 of 15 with the next step.
- Fix: check before the handler. Name the field, the valid fields, and "nothing was done, send it again". Aliases for `file_path`, `cmd`, `bash`, `grep`. Parse JSON strings for arrays and objects.

### A10. Broken JSON runs a hidden tool with empty arguments. High damage, rare. MEASURED
- Pydantic AI refuses broken JSON. For a hidden tool, `_write_tool_row` (`loop.py:2130`) takes every refusal as "not searched yet" and runs the tool with `{}`.
- `workspace_undo` with the arguments `{"actions": 1, "com` **ran and removed the file of the step before**. `shell_kill` also needs no argument.
- The same path hides the reason: the model sees its own call as `{}` and the error "missing 3 arguments". [17]: no broken JSON on 1017.
- Fix: test the arguments first. Never dispatch a call whose JSON does not parse. Answer: "The arguments were not complete JSON (cut after N characters). Nothing was done."

### A11. Two schemas are wrong. Medium. MEASURED
- `run_command`, our most used tool: `required` has `description`, `properties` does not (`tools.py:72-100`; `python` has it at `:216`). A model must guess the
  type. A host with grammar decoding can refuse the schema or drop the field. GUESS.
- `dashboard.widget`, `dashboard.patch`, `chat_document.rows[]`, `chat_document.chart`: objects without properties. `delegate_task.tasks`: an array without `items`. See [17] 3.1.
- Fix: complete them. Add one test over all tools: each required name is defined, each object has properties, each array has items.

### A12. "File not found" after `cd`: the repair does not work in production. Medium. MEASURED
- The shell keeps the directory after `cd app`. File tools always start at the root. A field `cwd` in the result should say this (`tools.py:275`).
- The executor's `SandboxEnvironment` has `root` but no `cwd` (`EX/environment.py:75`). `_moved_cwd` catches the error and returns nothing. So the field never
  appears. The runtime test passes because its fake shell has the attribute.
- A second `cd app` in the same run fails. [17] counts 23 failures of this class in 20 runs. This is one possible cause. GUESS.
- Fix: add the property (3 lines) and a test with the real wrapper. Better: resolve file paths from the shell's directory too, or reset the shell after each command.

### A13. The prompt contradicts itself. Medium. DOCUMENTED; effect not measured
| Text 1 | Text 2 |
|---|---|
| "Send as few messages as you can", "no progress updates" (`prompt.py:70`, `:78`) | "call `send_message` FIRST" (`agent_message.py:53`), and `agents.md`: "Before a long or costly job, say in one sentence what you will do" |
| "Never narrate problems" (`:75`) | "When something fails or blocks you, tell the user at once"; `soul.md`: "Say when a step failed" |
| The answer "is NOT a report of steps" | `agents.md`: "say in two or three sentences what you did" |
| "Do one step at a time" (`:48`) | "Call independent tools in the same round" (`:49`). [18] 3.5 saw no harm |
| "Send it only when the work is done", plain text ends the run | `finish`: "Call this when the task is fully done" |
| "A tool that is not in your list: call `search_tools`" | calls of hidden tools without a search do work |
- "How you work" also says `[clock]`, skills, memory and rename rules in parts. A chat about a file edit pays 660 tokens for web research rules.
- Fix: one owner per rule. "First message: one sentence. Then silence until the answer, except when you need the user." Move the research details into the `research` skill.

### A14. No check of the result before the end, except on web tasks. Medium. MEASURED
- `run_command("exit 3")` and `finish("All tests pass.")` in one turn: the run ends with "All tests pass." The model never saw the failure.
- "I will now search the web and then write the report." with no call is the final answer. [17]: 0 cases on 1017, so this is a small risk today.
- The answer check runs only for web tools (`loop.py:2365`). Code, file and mail tasks have none.
- Fix: a `finish` next to other calls runs the calls first and then asks again. If the run changed files and no command, test or read came after the last change, send one row:
  "Check the result once, then answer." No phrase lists. Build it from the tool record.

### A15. The repeat guard sees only equal neighbours. Medium. MEASURED
- 16 calls in the order A, B, A, B gave no note. Ten equal calls gave three notes, and all ten ran.
- [17]: a chain of 17 equal failing calls passed the notes.
- Fix: count (tool, arguments, result) over the last 12 calls. After the third equal failure, do not run the call. Return the old error and the valid form.

### A16. The end of a long run wastes steps. Medium. MEASURED
- At step 40 of 50 the note says "Stop searching now ... pack and send any files". For a repair with failing tests this is the wrong order.
- The last step sends no `tools`. The `tools` text is the start of the prompt, so the full history is a cache miss. DeepSeek can also write a tool call as text when the list is missing. GUESS.
- Fix: neutral text: "{left} steps are left. Finish the main goal first, then answer." Keep `tools` and send `tool_choice: "none"`; check first what each host does with it.
- 50 steps are the same for a "hi" and for a large coding task. Give the limit per kind of work.

### A17. The user can read a false "Not done". Medium. MEASURED
- Broken call of `write_file`, then a good one, then "a.txt is written". The app adds: "Not done: 1 action(s) in this task failed: write_file: 1 validation error: ...".
- Cause: the failure has no path, the success has one, so the pair (tool, target) does not match (`loop.py:2243`).
- Fix: a call that never ran does not belong in this list. A later success of the same tool clears an entry without a target.

### A18. Runtime notes look like user messages. Medium. DOCUMENTED; effect GUESS
- 12 kinds of notes use the role `user` with at least six forms (`[runtime]`, `[clock]`, `<answer_check>`, `## ACTIVE SKILL`, plain text). The system prompt explains only two.
- The empty-reply note has no mark at all. The last message of a task is the clock, not the request.
- Fix: one form, for example `<system-reminder source="clock">`, and one line in the system prompt. Put the clock row **before** the user's prompt. Both rows are new, so the cache cost is the same.

### A19. `search_tools` with a string says that it does not exist. Medium, rare. MEASURED
- `{"queries": "edit file"}` answers `unknown tool: search_tools`. The refused call goes to our registry, which does not know the library's tool (`loop.py:2153`).
- [17]: 0 cases in 55 calls. But after this answer the model has no reason to try again.
- Fix: own `search_tools` in our registry: accept a string, return name + one line of text, own description without "capability".

## 5. Findings: cost

| # | Finding | Severity | Fix |
|---|---|---|---|
| C1 | **No chat key goes to the provider.** The API sets `session_id` for sticky routing only with a chat hash. `/v1/chat/completions` passes no `request_meta`, so Agents never have one (`multiplex.py:2960`, `openai_compat.py` `_produce`). [17]: 97 calls lost their cache although the history only grew. DOCUMENTED; the link is a GUESS | High | send a hashed session key from the runtime, forward it as `session_id` / `user` |
| C2 | **Provider choice by output price only.** `_cheapest_provider` (`backend.py:397`) ignores cache price, speed and uptime. The marker `profile:standard` is not in the provider list, so `resolve_model` drops it and takes the cheapest. The chosen chain of `API/docs/PROVIDER_PICK.md` is not used. DOCUMENTED | High | pass `profile:*` through; else use the API's cost per turn |
| C3 | **A search costs more than the hidden tools.** 10,257 cached tokens cost about $0.00002 per round (0.002 $/M). One search with 32 k history costs about $0.003 (0.10 $/M) and a round of 4.6 s. One saved search pays for about 150 rounds. A search also adds up to 10 tools: "edit a file in place" finds 30 and adds 10, `call_user` among them. Prices: `PROVIDER_PICK.md`, 2026-12-15. MEASURED (sizes), GUESS (sum) | High | declare `edit_file`, `read_tool_result`, `job_output`, `ask_user`; load groups; cut results below half of the best score |
| C4 | **The size test does not see 7 declared tools.** `test_prompt_budget.py` does not bind `dashboard`, `send_message`, `react`, `rename_self`, `set_appearance`, `create_sidekicks`, `automation_result`. They cost 1,720 tokens. The test allows 7,350 in total; a real agent has 9,156. MEASURED | Medium | bind them in the test; hide all but `send_message`; show `automation_result` only in fired runs |
| C5 | Things that break the prefix: a found tool (list grows before `search_tools`), a changed connector or approval state, the last step, a changed skill file, the first 16 k step of old tool results, each new summary, a change of effort or model. DOCUMENTED | Medium | write the reason into the trace; keep the list fixed inside a run |
| C6 | Every shell result repeats `timed_out`, `stopped: null`, `timeout_ms`, `duration_s`. Every page has the untrusted note three times (`notice`, `untrusted_data`, end tag). MEASURED | Low | send only fields that are not normal |
| C7 | MCP results carry the same data as `content` and `structured` (`mcp_client.py:2728`). See [17] | Medium | send one |

## 6. Findings: speed

- **S1. A long tool call can look dead.** The stream must show an event within 45 s (`loop.py:414`). The API sends a tool call only when it is complete. With thinking off, a
  `write_file` that needs longer has no earlier event. The call is retried, then the run moves to another model. DOCUMENTED, not run. Severity low with thinking on. Fix: a small progress event in the API.
- **S2. Fallback order.** 1214, then 1017, then Mistral Small (`backend.py:83`), after two short retries, for the rest of the run. The answer does not say so. Fix: other providers of 1214 first; tell the user.
- **S3.** One search is one more round (4.6 s at p50 [17]). See A3 and C3.

## 7. Good, keep it

- System prompt frozen per session, new facts only at the end. Found tools stay declared in a fixed order.
- The store is the only truth. Each call gets exactly one result row, also after a Stop or a crash ("unknown outcome", no blind repeat).
- Read-only tools run side by side (10), writes are barriers, results stay in order.
- A foreground command over its time becomes a background job. It is never started twice.
- `edit_file` errors: "matched N times; provide a more specific old_string or set replace_all". This is the model for all errors.
- A call of a hidden tool by its exact name works.
- Ladder in large steps, tested for cache stability. Overflow: compact once, ask again.
- Skills load on demand and come back after a summary. Untrusted blocks with a random id.
- `web_fetch` with `fields` and `grep`; `run_tool_script` for many calls.
- Answer check with high effort and few rounds. It fails open.
- Budgets, wall clock of 2 h, caps for children, empty-stream retry.

## 8. Fixed for all models, should be per model

| Setting | Today | Where | For 1214 |
|---|---|---|---|
| Result limit | 5,120 characters | `tool_spill.py:42` | by tool and by window (A2) |
| Browser limit, fold | 6,000 characters, 3 newest whole | `mcp_client.py:91`, `context.py:549` | larger (A4) |
| Output limit | 32,768 with thinking | `backend.py:76` | higher for `high` / `max`, or handle `length` (A6) |
| Tail kept whole | at most 10,000 tokens | `context.py:500` | 1 M window: 40,000 or more |
| First shortening | 30 % of the input budget (236 k) | `context.py:488` | test an absolute value near 100 k |
| Drop of old task tools, idle time | 16 k tokens, 30 min | `context.py:543`, `:532` | by the cache life of the provider |
| Hidden tools | always hide | `tool_search.py` | by cached price and window (C3) |
| Steps | 50, wrap-up at 80 % | `runtime.py:478`, `loop.py:485` | by kind of work |
| Effort | one per run, aux `none` | `backend.py` | keep one per run (cache); aux at least `low` for summaries |
| Passback | list of name parts | `pai/model.py:163` | a field of the model catalogue |
| Tokens per character | 4 | `context.py` | corrected by real usage; only the first call is off |
| Prompt text | one for all | `prompt.py` | allow a short addition per model family |

**Already in the working tree at 19:30 (not committed, not reviewed by me):** an argument check with field names and valid values and JSON strings
for arrays (`registry.py`, A9), and work on `reasoning_content` in the API (`openai_compat.py`, `multiplex.py`, `reasoning_details.py`, A1). The child part of A1 needs its own change.

## 9. What to copy

All items are our own code. No licence question.

| Idea | Source | Our file | Status (checked) | Expected effect on DeepSeek | Effort | Priority |
|---|---|---|---|---|---|---|
| Passback through the API and in children, test of the full chain | A1 | `openai_compat.py`, `pai/model.py`, `runtime.py` | API part in work | fewer repeated thoughts, better chains | S-M | P1 |
| Limit per tool, true footer, guard knows the shown lines | A2 | `tool_spill.py`, `file_edit.py`, `tools.py` | missing | fewer rounds, no lost code | M | P1 |
| Browser aliases and group loading, better cut note | A3, A4 | `registry.py`, `tool_search.py`, `mcp_client.py`, `prompt.py` | missing | browser tasks start at all | S-M | P1 |
| `edit_file` always visible, new prompt line | A5 | `tools.py`, `tool_search.py`, `prompt.py` | missing | small edits instead of rewrites | S | P1 |
| Go on after `length` | A6 | `loop.py`, `subagents.py` | missing | no silent half answers | S | P1 |
| One default model; children on the task's model | A7 | `backend.py`, `executor.py`, `runtime.py` | missing | the tests and the product use 1214 | M | P1 |
| Summary: more tokens, blocks, cut check | A8 | `backend.py`, `context.py` | missing | long tasks keep the open items | S-M | P1 |
| Never run a call with broken JSON | A10 | `loop.py` | missing | no wrong undo | S | P1 |
| Schema test over all tools | A11 | tests, `tools.py`, `dashboard.py` | missing | fewer empty objects | S | P1 |
| Chat key for sticky routing; pass the profile | C1, C2 | `pai/model.py`, `backend.py`, API | missing | more cache hits, better hosts | S-M | P1 |
| `cwd` in the wrapper | A12 | `executor/environment.py` | broken in production | fewer path errors | S | P2 |
| One rule for messages, research rules into the skill | A13 | `prompt.py`, `agent_message.py`, seeds | missing | clearer behaviour, about 400 tokens less | S | P2 |
| Check step after changes; `finish` waits for its neighbours | A14 | `loop.py` | web only | fewer false "done" | M | P2 |
| Repeat guard with a window and a stop | A15 | `loop.py` | equal neighbours only | ends dead loops | S | P2 |
| Last step with `tool_choice: none`, neutral wrap-up | A16 | `loop.py` | tools removed | cache hit on the longest request | S | P2 |
| Clear the false footer | A17 | `loop.py` | missing | no wrong message to the user | S | P2 |
| One form for notes, clock before the prompt | A18 | `loop.py`, `clock.py`, `sources.py` | mixed | small, unknown | S | P3 |
| Own `search_tools` | A19 | `tool_search.py` | library text | small | S | P3 |

Suggested order for tests on 1214: A1, A2 + A5 together, A3 + A4 together, then C3. Change one group at a time.

## 10. Not verified

- How 1214 reacts to any of these changes. This audit only shows what the harness sends.
- The exact token counts of DeepSeek's tokenizer.
- Real page snapshots with our limits. I read the limits and tested the search, not a live page.
- What each host does with `tool_choice: "none"`, with a required but undefined field, and with `reasoning_content`.
- The current host database. I used only the bench copy of October, which holds runs of another model. [17] has the current numbers.
- Tools that need a live binding (mail, goal, plan, secrets, peers). I read their code only in part.

Helper files (local, not in git): `_scratch/deepseek-research/16/` with `capture.py` (mock transport), `exp1.py` to `exp8.py`, and their logs.
