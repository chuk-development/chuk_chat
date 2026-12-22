# Topic memory: evaluation results

Status 2026-12-22 (CHAT-381): **not finished.** The runs stopped when the
server banned the home address (see "Incident"). There is one complete engine
run and no complete baseline. `held_out` and `long` did not run.

## Numbers so far (dev)

Model for all: `deepseek/deepseek-v4.1-flash-1017`, reasoning off. Do not
compare the two columns: they cover different cases and graders.

| Metric | Engine, first full run | Embedding add-only, part |
|---|---|---|
| Cases in the numbers | 128 of 128 | 53 of 128 |
| Candidate recall@1 / @3 / @8 | 89 / 93 / 93 % | 83 / 100 / 100 % |
| Decision accuracy (items) | 73.0 % (137) | 34.6 % (52) |
| Decision accuracy, old fact was found | 78.5 % (93) | 29.2 % (48) |
| Duplicate rate | 6.9 % | 13.0 % |
| Stale rate | 24.1 % | 100 % |
| Lost-fact rate | 21.6 % | 0 % |
| Answer accuracy (items) | 75.5 % (155) | 96.6 % (58) |

Notes on the engine run:

- It already has the repair of the claim id (cause 1). Before it, a run over
  5 cases had 0 of 6 decisions right.
- `upkeep()` crashed in all 5 upkeep cases, because the engine files changed
  during the run. Those cases say nothing.
- It used the old labels and the old duplicate rule (see "Labels").
- The other 75 embedding cases failed with HTTP 403.

### What the lost and stale numbers are made of

Read again by hand from the stored result of the first run. No new run.

| Lost facts: 55 of 255 (21.6 %) | Items | Share |
|---|---|---|
| The model copied the JSON schema back, the source stayed pending (7 sources, 39 items in 5 file summaries) | 41 | 75 % |
| The extraction left the fact out: corrections, uncertain statements, a door code | 8 | 15 % |
| Not lost, but moved to History by mistake: 2 by the decision, 1 by the event date, 1 by a claim of the same source | 4 | 7 % |
| Wrong label ("day of death" for "died"; a knee that is better) | 2 | 4 % |

| Stale facts: 13 of 54 (24.1 %) | Items | Share |
|---|---|---|
| Decision: `conflict` for an older chat (3), facts about a dead pet not ended (2) | 5 | 38 % |
| Extraction: a correction or a change was dropped or misread | 3 | 23 % |
| Event date | 1 | 8 % |
| Wrong label ("closed the account", "the old phone is in the drawer", "no signal") | 3 | 23 % |
| Not valid: `upkeep()` crashed because the code changed during the run | 1 | 8 % |

So 53 of 55 lost items and 9 of 13 stale items are engine failures. Without the
labels and the crash the rates are 20.8 % lost and 17.0 % stale. Without the
file summaries 16 of 206 facts (7.8 %) count as lost. Most of the loss is one fault,
the answer format, which the installed host had too. Its fix is in the code and not
measured. The two labels are corrected (`dependent_change-07`, `multi_session-06`).

### Forget guard, word rule alone (dev, no calls)

The word rule of `topic_takeover` decides alone when it hits. On 52 dev pairs it
drops two statements that say something else: after "the ex is called Svenja"
also "the girlfriend is called Paula", and after "has a dog" also "is allergic to
dogs". The limits 0.75 and 0.70 need vectors: step `guard-dev` of the plan.
"Has a dog named Rex" stays after "has a dog", as far as the words decide.

## Causes of the failures in the first run

| Cause | Seen in | Fix | Measured? |
|---|---|---|---|
| 1. The model wrote the claim text, not its id, in `claim`: each decision became `new` | all decisions | `claim_id` with short names (`c1`, `f3`); a wrong id falls back to the order | yes: 0 of 6 to 73 % |
| 2. The JSON schema stood in the prompt and the model copied it back as its answer: the source stayed pending | 8 answers; most lost facts, 5 of 6 file summaries | an example of the answer instead of the schema (`adapters.with_shape`) | no |
| 3. The event date was the day of the appointment, so the order of two facts was wrong | thesis, birthday | prompt; code cuts a date after the source to the day of the source | no |
| 4. `replace` where two people or papers disagree; `conflict` for an old chat that came late | contradiction, import order | new decision prompt | no |
| 5. A short correction ("no, the sixteenth") had no context | speech errors | the user's last 6 facts of 14 days go into the extraction as context | no |
| 6. Uncertain or reported statements, codes and list items were left out | several | extraction prompt | no |
| 7. The recall threshold 0.45 cut right answers (right lines from 0.32) | about 8 questions | 0.35; "in February", "2024" and past verbs also search History | no |
| 8. One claim put another claim of its own source into History | back again | code rule | no |

Threshold: on dev the right line had a cosine from 0.32 up. The best wrong line
for a question without an answer had 0.29 to 0.72. So no threshold separates
"known" from "unknown"; the reader must say it. 0.35 only cuts other subjects.
It still needs the check on a large index.

## Other changes

- **Texts without a date.** `Source(dated=False)`: the fact gets no date. It
  never replaces a dated fact; the result is a conflict. A statement after the
  import day is newer than the file. A date in the text counts.
- **Fewer requests.** One embedding request per batch (was up to three).
  `ingest_many` files the claims of up to 12 sources together and reads up to
  8 small sources in one call.
- A line that the user changes in a file gets the day of the change.

## Labels and grader

- Two lines from one source count as doubled only when they have the same words
  ("drives a Mazda", "bought the Mazda used" are two facts).
- `unopened_file-02`, `update-02`: "closed the account" and "the old phone goes
  in the drawer" counted as stale. They are right.
- `same_name-02`: an answer that named both people counted as wrong. Now the judge.
- `speech_errors-07`: the date of that Thursday counts too.
- `back_again-04`, `edit_then_note-04`: errors in the new matchers.

New cases: `back_again`, `upkeep`, `forgotten`, `edit_then_note` (8 each) and
`summary_import` (10), split over dev and held_out before the tuning.
The person who tuned the prompts wrote these cases and saw the texts of some
older held-out cases while reading the authoring files. So `held_out` is not
fully blind.

## Cost

Upper limits: the most expensive provider of the model is counted.

| Run | EUR |
|---|---|
| Engine, 5 cases | 0.038 |
| Engine, dev | 0.710 |
| Append, stopped after 6 cases | 0.016 |
| Embedding, dev, 53 cases | 0.087 |
| Total | 0.85 of 10 |

## Incident 2026-12-22 04:38

The account token expired before the host renewed it. The runner sent several
calls at the same time and each got a 401. CrowdSec on dps banned the home
address for 36 h. The host's own calls then got 403, and each group of 403
answers starts a new ban. The runner now waits for a valid token, has at most
4 calls in flight and stops at the first 403.

## Next steps

1. The owner decides about the ban. Until then no call to a chuk host.
2. `python -m topic_memory.plan --stage dev`: baselines, rounds r0 to r4 and the
   present state, two more models, guard, import cost, `long`. About 6 h.
3. Read the failures, tune on dev if needed, then `--stage final` once.
4. The import estimate comes from `long-bulk` and `pages-20-bulk` (times 10
   for 200 pages).
