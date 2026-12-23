# The large memory test

The small test (`../README.md`) gives a reader the hits once. A real Sidekick
searches again. This test gives an AI the memory tools of a Sidekick and lets
it search up to 8 times. The memory is large. The question is: does the memory
show the AI the right place?

## Run

From `agents/bench`:

```bash
# The whole test in one command. Start it again to go on after a stop.
.venv/bin/python -m topic_memory.big --key-file KEYFILE --name before --engine _scratch/big/engine-before
.venv/bin/python -m topic_memory.big --name before --report    # tables of what is there; no calls
.venv/bin/python -m topic_memory.big --dry-run                 # the stages; no calls
.venv/bin/python -m pytest topic_memory/big/tests              # offline
```

`TOPIC_MEMORY_ENGINE=FOLDER` in front of pytest takes the runtime from there.

`KEYFILE` holds the Melious key and nothing else. It is read once at the start
and can be gone after that. The key stays in memory only. If the worker dies,
the command starts it again by itself.

For a second engine: another `--name`, and `--engine` without a value for the
engine in the working tree. The questions are the same, so the runs can be
compared question by question.

The order in the command: one tiny call and a look at who paid, 20 questions,
the checks of `smoke_problems`, then the large part. Exit codes: 0 done,
2 stopped (limit, refusal), 3 some calls failed (start again), 5 the smoke run
is not good.

Everything is in `_scratch/big/` (ignored by git): `runs/<name>/answers.jsonl`,
`report.md`, `log.txt`, `memories/`, and the shared caches `chat.sqlite`,
`vectors.sqlite` and `ledger.sqlite`.

## What stops it

- `--max-energy` (200,000), over all starts of one run.
- The first answer that energy did not pay (`paid_with`). Until one answer is
  seen, only one call is in flight.
- An empty plan, or HTTP 401, 402, 403 or 404 of the plan.
- `--max-embed-eur` (1 EUR), over all runs, and the first 403 of the account.

A 429 makes it slower. When nothing answers, it waits and tries again.

## The memories

| Memory | Content | Way in |
|---|---|---|
| `world-1000`, `-5000`, `-20000` | One fictional person over 12 years: cars, flats, doctors, people, projects, trips, devices, contracts. Many names are nearly equal | Files directly; what the user "told last" through the real ingest |
| `notes` | 12 long German spoken notes with slips of the tongue | Real ingest |
| `files` | A ZIP of about 135 pages, German and English | Real file import and upkeep |
| `locomo-*` | LoCoMo, 10 chats, 1,986 questions | Real bulk import |

The three worlds have the same 357 questions. A larger world has the same first
things and more others. LoCoMo is under CC BY-NC 4.0: use it for internal tests
only, and do not use its numbers in advertising. About 6 % of its answers are
known to be wrong.

## The ways to look up

| Way | Tools |
|---|---|
| `engine` | What `register_topic_tools` offers, without the tools that write. Its index is in the prompt and its recall stands before the question, as in a Sidekick |
| `embed` | One vector search over an add-only list. It has the same facts and the same extracted claims, but nothing was decided about them |
| `files` | `list_files`, `search_text`, `read_file` on the same Markdown files |

Same model, same loop, same limit. A long tool result is cut as in the runtime.

## What is measured

- **Right place shown or opened.** For each needed fact: its line was in a tool
  result, or its topic was named next to a hit, or the topic was opened. A plain
  list of all topics does not count.
- **Right line seen.** Only the line itself counts.
- **Right answer.** Code looks for the value. If it is not there, or an old value
  is there too, a model judges.
- **Tool calls, tokens, seconds.** Without the time that a call waited for a limit.
- **Why it is wrong.** `not stored`, `not found` (stored, never seen), `read wrong`
  (seen), `invented` (the memory does not hold it). In LoCoMo a model decides
  this from the lines.
- **Side view.** The rank in one plain search; lost, stale and double lines.

## Limits

- The facts of the worlds come from templates. Real notes are less regular.
- Direct filling gives no entity and no attribute, so the write path finds an
  old fact there by vector and words only.
- Upkeep runs only after the file import. The worlds never had one.
- The model answers without reasoning.
- The AI, the memory model and the judge are the same model.
- `read_tool_result` is always offered. In a Sidekick it is behind `search_tools`.
