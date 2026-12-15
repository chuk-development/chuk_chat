# Sidekick eval: real tasks through the real executor (CHAT-302)

A loop to make the Sidekick give the best result, not a fast one. It runs a
task through the same code as the live host and shows exactly what the agent
did. Use it before and after every change to the prompt, a skill or the loop.

## What runs

`scripts/sidekick_eval.py` builds a real `Executor` from this checkout:

- the account's real model route through api.chuk.chat (the token comes from
  `~/.local/share/chuk-agents/account.json`, used WITHOUT the refresh token,
  so the owner's login never rotates);
- the host-side Playwright browser (`local_browser_mcp_entry`, the same
  `mcp__playwright__browser_*` tools as a cloud computer);
- the shipped skills, seeded into the task's workspace as the host does;
- `web_search`, `web_fetch`, `run_command`, `read_document` and the rest.

No Flutter, no app, no relay. Each task gets a fresh session. A task can
steer a second message into the run after N seconds (as the user did).

```bash
agents/host/.venv/bin/python scripts/sidekick_eval.py               # all tasks
agents/host/.venv/bin/python scripts/sidekick_eval.py merci_kiel --label v5
agents/host/.venv/bin/python scripts/sidekick_eval.py merci_kiel --effort high
AGENTS_ANSWER_CHECK=0 agents/host/.venv/bin/python scripts/sidekick_eval.py merci_kiel --label nocheck
```

It costs credits: one task is about 30 to 400 seconds of the run's model.

## Where to look

- `_scratch/sidekick_eval/<stamp>-<label>/<task>.json`: the final answer,
  the tool calls with arguments, wall time, the task's checks.
- `.../<task>.events.json`: every frame the executor sent.
- `.../log.txt`: runtime logs, incl. `answer check continue|done ...`.
- Debug UI, all eval runs (thinking, each tool call, results, times):

```bash
systemd-run --user --unit=sidekick-eval-debug --collect \
  agents/host/.venv/bin/agents-host debug --port 8792 --host 127.0.0.1 \
  --workspace _scratch/sidekick_eval/home --trace-dir _scratch/sidekick_eval/home/trace
# http://127.0.0.1:8792
```

The live host's own debug UI stays on 8791. The live runs are in
`~/.local/share/chuk-agents/executor-state.db` (`runs`, `messages`).

## Tasks

`scripts/sidekick_eval_tasks.json`: prompt, optional `steer`, and `checks`
(intent, must, known facts) for the reviewer (a human or Claude). Add a task
for every real failure the owner reports, with the facts checked by hand.

## What we changed and what it did (2026-12-15)

The failure: "wo gibt es gerde goser mercie packunge in kiel gunstig" ended
after 45 s and 6 rounds with snippet prices of 250 g packs, the typo in the
status line, an invented address, and it stopped when the user asked a side
question. The right answer: Merci Große Vielfalt 675 g at CITTI Kiel for
11,49 EUR (flyer KW 50, valid 09.-15.12.), Metro/Selgros only with a trade card.

| Run | Change | Result |
|---|---|---|
| baseline | none | 45 s, no browser, 250 g filler |
| effort high | reasoning high | 89 s, 400 g named, still filler, no browser |
| v1 | `# The best result` rules, interim sentence with the right spelling | 146 s, browser, big packs first, still filler |
| v3 | + answer check + `shopping` skill | 368 s, CITTI 675 g 11,49 EUR found, unchecked prices marked, "nicht gefunden" per shop |
| v3-nocheck | same without the answer check | 269 s, back to 250 g filler |

So the answer check is the lever; the rules and the skill help it.

## The parts

- `agents/runtime/src/chuk_agents_runtime/answer_check.py`: before the final
  answer of an interactive run that used a web or browser tool, the aux model
  reads the request (with steered messages), a short tool log and the draft.
  It says `done`, or `continue` with the concrete missing work. On continue the
  draft is dropped (the user never saw it), an `<answer_check>` row goes into
  the run and the run continues. At most 2 refusals, none with fewer than 4
  model steps left or after 12 minutes. Fails open. Off: `AGENTS_ANSWER_CHECK=0`.
  The check writes no answer itself. Hooked in `loop.py` at both ends of a
  run (bare text and the `finish` tool).
- `prompt.py`, `# The best result` (+ `_add_best_result` for stored prompts).
- `agents/skills/builtin/shopping/SKILL.md`: exact product and size first,
  the shops of the place (regional chains too), each shop's own flyer (PDF:
  `pdftotext`) or store page in the browser, trade-card / app conditions,
  no filler.
- `agent_message.py`: the interim sentence writes names in the right spelling.

## Open

- More task types in the set (travel, a product spec, a local service, news).
- The same ideas for the normal chat (Dart loop, `lib/services/tool_call_handler.dart`).
