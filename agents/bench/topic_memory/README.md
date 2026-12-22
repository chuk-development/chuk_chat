# Evaluation of the topic memory

It measures `chuk_agents_runtime.topic_memory` against the contract in
`docs/agents/TOPIC_MEMORY.md`. The cases were written without a look at the
engine. Keep it so: change a label only when the label is wrong.

## Run

From `agents/bench`:

```bash
.venv/bin/python -m topic_memory --dry-run                      # no calls
.venv/bin/python -m topic_memory --limit 17                     # one case per category
.venv/bin/python -m topic_memory --split dev --max-cost 2       # the engine
.venv/bin/python -m topic_memory --memory append                # baseline a
.venv/bin/python -m topic_memory --memory embed                 # baseline b
.venv/bin/python -m topic_memory --split long
.venv/bin/python -m topic_memory --compare topic_memory/results/OLD.json
.venv/bin/python -m pytest topic_memory/tests                   # offline
```

Other options: `--category` (repeat it), `--model`, `--provider`, `--jobs`,
`--rpm`, `--seed` and `--sources` (long split), `--keep-work`. Results go to
`results/` (ignored by git): one JSON file and one Markdown table.

The token comes from `AGENTS_ACCOUNT_TOKEN` or from the account file of the
host. The runner never refreshes it. `--max-cost` is a hard stop: the worst
case of a call is reserved before it is sent. The runner sends no call with an
expired token and stops at the first 403: on 2026-12-22 a burst of 401 answers
made CrowdSec ban the home address on the server. Answers are kept in
`results/cache.sqlite`, so a repeated prompt costs nothing; `--no-cache` turns
that off for clean timings. `--bulk` files all sources with one `ingest_many`. Exit code 2: the limit stopped
the run. Exit code 3: some calls failed; those cases are not in the numbers.

## The whole plan, without a person

```bash
.venv/bin/python -m topic_memory.plan --stage dev --dry-run   # the steps
.venv/bin/python -m topic_memory.plan --stage dev             # about 6 h, resumable
.venv/bin/python -m topic_memory.plan --stage final           # held_out, once, after the tuning
```

It stops at the first 403, at `--max-cost` (8 EUR for all starts together) and
when a step fails three times. Started again, it goes on where it stopped. Engine
and baselines get the same cases: three per category on dev, all on held_out.
A single run is resumable too: give it a `--name`.

`python -m topic_memory.guard` measures the two similarity limits of the forget
guard (`topic_takeover.SAME_SCORE`, `KNOWN_SCORE`) on labelled pairs.
`--split pages` is a generated summary of `--pages` pages, for the import cost.

## Data

| Split | Content |
|---|---|
| `dev` | 128 cases. Tune on these only |
| `held_out` | 84 cases. Run them to confirm a result. Failed cases stay hidden |
| `long` | One generated person, eight months, 320 sources |

The cases are written in `authoring/part*.py` (short form, see
`authoring/dsl.py`). After a change run
`.venv/bin/python -m topic_memory.authoring.build`. It checks the labels.
All people are fictional.

## What is measured

- **Candidate recall@k.** Before a source goes in, `recall()` gets the claim
  (for a restated fact: the restated words). The old fact must be in the first k hits.
- **Old fact shown to a model.** The text of the old fact stands in a prompt
  that the engine sent for this source. This is the lookup that the write path
  really did.
- **Decision accuracy.** The decision is read from the topic files before and
  after the source. A second row counts only the cases where recall found the
  old fact. So a weak decision is not hidden behind a weak lookup.
- **Duplicate, stale and lost-fact rate.** From the files at the end of a case.
- **Answer accuracy.** `recall()` gives at most 8 facts to a fixed reader
  model. Code grades the answer. Free text goes to the judge
  (`prompts/judge.md`).
- **Tokens and seconds per source.** Use `--jobs 1` for clean times: the
  seconds include the wait for the rate limit.

The interval is a 95 % Wilson interval over cases, because items of one case
depend on each other. `--compare` tests two runs case by case. Do not call a
change progress when it says "no clear difference".

Baseline a gives the newest 8 lines to the reader, not the full file.

## Limits of the set

- Matchers look for names, numbers and words. A correct line in very unusual
  words counts as lost. Read `failures` in the JSON before you trust a small number.
- One category has 4 cases in `held_out` and 6 in `dev`. That finds a broken
  category, not a small gain.
- Most cases have 1 to 4 sources. Only `long` tests a large index, and its
  sentences come from templates.
- One author wrote and labelled all cases. Some labels are judgement calls;
  these accept more than one decision.
- `undo()`, `edit_fact()` and `move_fact()` are not covered. Edits and moves go
  through the files and `sync_files()`; `upkeep()` and `forget_fact()` are called.
