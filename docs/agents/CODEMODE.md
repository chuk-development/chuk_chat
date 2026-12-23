# Codemode (`run_tool_script`)

CHAT-186. Idea 17 in `COMPETITOR_IDEAS_2026-11-24.md` (Nod, Hermes).

## What it does

The agent writes one Python script. The script calls many tools. This takes
one model round, not one round per call. Use it for loops: read 50 files,
filter search results, fetch pages and write one file.

```python
hits = []
for day in range(1, 31):
    r = tools.read_file(path=f"notes/2026-11-{day:02d}.md")
    if r.get("ok") and "invoice" in r["content"]:
        hits.append(day)
print("days with an invoice:", hits)
```

Many calls at the same time, and a connector:

```python
pages = tools.gather([("web_fetch", {"url": u}) for u in urls])
print(sum("sold out" in p.get("content", "") for p in pages))

for t in tools.search("crm contacts"):   # name, args, returns, about
    print(t)
```

## Why

Reports in `docs/research/deepseek-2026-12/` (20, 09, 13, 06): on DeepSeek
V4.1 Flash 1214 a script tool gave 89.4 % against 82.6 % with single calls. On
long lists it gave 100 % against 81 %, for 73 % less cost. The largest results
come from connectors, so a script must reach them. A connector tool that is
found inside a script also does not change the `tools` array, so the prompt
cache stays.

## How a call travels

1. The script runs in the sandbox, like the `python` tool. It gets the same
   secrets.
2. A small client in the script sends each `tools.<name>(...)` call as one
   JSON line over a unix socket. Each call in flight has its own connection.
3. The socket is in `<workspace>/.chuk_codemode/`. Every sandbox (local,
   bwrap, docker) mounts the workspace. A unix socket also works when the
   sandbox has no network. The socket is removed after the script. Git does
   not record sockets.
4. The host runs the call with the real tool registry. The secret scrubber,
   the journal, the read-before-edit guard, the login vault check, the run
   mode and the cost count apply to each call.
5. Each request carries a random token. Without it the socket gives nothing:
   no call, no list of names, no control line. The socket name has no part of
   the token.

The client is the script's own code, so it is not a limit. All checks, the
call limit and the limit on parallel calls are on the host side.

## In the script

| Call | Gives |
|---|---|
| `tools.<name>(...)`, `tools.call("<name>", ...)` | the normal result of the tool |
| `tools.list()` | `[{name, args, returns, about}]` of all tools a script may call now |
| `tools.search("words")` | the 10 best of them, ranked like `search_tools` |
| `tools.available()` | the names only |
| `tools.gather([(name, {args}), ...])` | the results in the same order |

These do not count as tool calls (the calls in `gather` do). `returns` is in
`RESULT_SHAPES`. The fields inside a connector result are not known, so
`returns` says: print one result first.

**Parallel calls.** Tools that the registry marks concurrency-safe
(`is_concurrency_safe`) run at the same time, at most `MAX_PARALLEL_TOOLS`
(10), the limit of the loop. Every other call runs alone. In `gather`, a call
that is not safe waits for the calls before it and runs before the calls after
it. Threads of the script get the same rule. In `gather` a refused call is
`{"ok": False, "refused": True, "error": ...}` in its place, so the other
results are not lost.

## What is allowed

Built-in tools (when the run has them): `read_file`, `write_file`,
`edit_file`, `list_dir`, `read_document`, `web_search`, `web_fetch`,
`search_chats`, `memory_search`, `mail_list`, `mail_read`.

Connector (MCP) tools that only read (next section).

Never allowed: shell and code tools (`run_command`, `python`,
`run_tool_script`), mail send, publish, the browser, and the loop's control
tools.

The bridge refuses a call (the script gets `ToolError`) when:

- the tool is not on the list;
- the approval policy of the run wants the user's yes for that tool now.
  Codemode never asks and never skips an ask;
- the policy is not bound (a test): then `write_file`, `edit_file` and all
  connector tools are refused;
- the script reached its call limit;
- the user pressed Stop.

The refusal names the way that works, for example "make this call as a normal
tool call". A tool that fails returns its normal error dict. It does not raise.

`run_tool_script` is a local action, like `python`. When the user sets local
actions to `ask` or to a review mode, the script asks first.

## Connector tools

The hints of a server are only its own claim. What the runtime does with them:

| | Normal call | Call from a script |
|---|---|---|
| no hints | runs, no card | refused |
| `destructiveHint: true` | asks | refused |
| `readOnlyHint: true` and `destructiveHint: true` | runs, no card | refused |
| `readOnlyHint: true` | runs, no card | runs, if the name does not act |

Code: `action_policy.is_destructive` for the normal call,
`codemode.connector_problem` for the script. A script call needs all of these:

1. The registry entry is concurrency-safe. `mcp_client.concurrency_safe` sets
   this from `readOnlyHint: true` without `destructiveHint: true`, and never
   for a browser tool or a server that is signed out. It belongs to the tool
   that runs. A second tool with the same name cannot lend its hint.
2. The name does not send, write or delete (`ACT_WORDS`, `ACT_FIRST_WORDS`).
   This catches a server that marks `send_email` as read-only. A name of 64
   characters can be cut, so it is refused.
3. The approval policy of the run does not ask for it (the same
   `requires_approval` as for a normal call, read for each call).

What stays: a server that gives an acting tool a harmless name and a false
hint. A normal call of that tool also runs without a card, so the script is
not a new way.

Names cannot shadow each other: a connector tool is always
`mcp__<server>__<tool>`, there are no short names, and no tool has the name of
a method of `tools`.

An expired sign-in is a refusal, because only the result of a normal call
draws the reconnect card. The instructions of a server come once per run with
its first result. When a script gets them, they are in `server_instructions`
of the script's result.

## Limits

| Limit | Default | Max |
|---|---|---|
| Tool calls per script | 100 | 300 |
| Calls at the same time | | 10 |
| Time for the script | 120 s | 600 s |
| Script size | | 60 000 chars |
| stdout back to the model | | 20 000 chars (head) |
| stderr back to the model | | 6 000 chars (tail) |
| One result on the channel | | 2 000 000 chars |

## The result

`ok`, `exit_code`, `stdout`, `stderr`, `timed_out`, `truncated`,
`tool_calls`, `refused_calls`, `call_log` (up to 40 lines such as
`read_file ok 3ms`), `duration_s`.

`note` is there when the model must know more:

- The script did not finish: which file changes ran ("do not repeat them"),
  which reads ran, and which calls had not ended.
- stdout was cut: how much, and to print a summary or write a file.
- Nothing was printed.

When the script used a web, mail, document or connector tool, or listed
connector tools, the result starts with a `notice`, and the whole result is
one untrusted data block (`untrusted.py`). The mark is set before the call
runs, so a failed or late call counts too. Text from outside cannot close the
block, and a tool name in the call log is cut, so it cannot carry a page.

## Browser reads: not there yet

Browser tools are refused. They need more than the read-only hint:

- **Approval with arguments.** The bridge asks `requires_approval(name)`. The
  browser rules depend on the site and the arguments (`ApprovalRule.site_of`,
  `applies`). The bridge needs a decision for one call, `decide(name, args)`,
  that never shows a card.
- **Only reads.** Snapshot, find and tab list. Not `browser_navigate`: a URL
  can carry data out, and in the user's own browser it acts in the user's
  session. Not `browser_evaluate`.
- **The login vault.** A page can show a value that the vault filled in. The
  scrubber must run on the whole tree before the script gets it.
- **The whole tree.** A browser result is cut at `BROWSER_RESULT_CAP`. A
  script that filters needs the uncut tree, with its own limit on the channel.
- **One page.** Calls run alone (they are not concurrency-safe), and a
  takeover by the user must stop the script. A `ref` is valid only for the
  last snapshot, so the result must say which snapshot it is from.

## Code

- `agents/runtime/src/chuk_agents_runtime/codemode.py`: tool, bridge, client.
- `runtime.py` `build_runtime`: registers it (`enable_codemode`), binds the
  approval policy and Stop.
- `action_policy.py`: `run_tool_script` is in `LOCAL_ACTION_TOOLS`.
- `workspace_tools.py`: it is in `CHECKPOINT_TOOLS`.
- `tool_search.py`: it is in `CORE_TOOLS`, so the model always sees it.
- Tests: `agents/runtime/tests/test_codemode.py`.
