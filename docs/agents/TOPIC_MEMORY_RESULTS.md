# Topic memory: evaluation results

2026-12-22, CHAT-381. Model `deepseek/deepseek-v4.1-flash-1017`, reasoning off,
embeddings `qwen3-embedding-8b` (1024). How it is measured:
`agents/bench/topic_memory/README.md`.

## Result: one target is missed

`held_out`, 84 cases, run once after the tuning. In brackets the 95 % interval.

| Target | Limit | Engine | Reached |
|---|---|---|---|
| Stale | <= 8 % | **13.3 %** (6 to 27), 6 of 45 | **no** |
| Lost | <= 8 % | 0.0 % (0 to 4), 0 of 164 | yes |
| Duplicates | <= 5 % | 2.3 % (1 to 8), 3 of 131 | yes |
| Answers | >= 88 % | 95.7 % (89 to 98), 90 of 94 | yes |
| Clearly better than both baselines on stale | | 32 cases better, 0 worse, p < 0.001 | yes |

Four of the six stale facts are in one category, `speech_errors` (4 of 6 there).
One is in `update`, one in `import_order`. The texts of the failed held-out cases
were not opened, so the cause is not known, and wrong labels are not excluded. The
number stands as it is.

| held_out | Engine | Embedding add-only | Append-only |
|---|---|---|---|
| Lookup recall@1 / @3 / @8 | 92.5 / 100 / 100 % | 90.9 / 100 / 100 % | 78.8 / 100 / 100 % |
| Decision accuracy (86) | 94.2 % | 30.2 % | 30.2 % |
| Decision accuracy, old fact found | 92.5 % | 10.6 % | 10.6 % |
| Duplicates | 2.3 % | 16.9 % | 16.9 % |
| Stale | 13.3 % | 93.3 % | 93.3 % |
| Lost | 0.0 % | 1.8 % | 1.8 % |
| Answers (94) | 95.7 % | 91.5 % | 92.6 % |

**The answers are not clearly better than the baselines** (p = 0.34 and 0.55). In
a case with 2 to 4 sources a good reader sorts out old and new by the dates. A
memory with thousands of facts is where the engine should win; no baseline was
run on `long`.

## Dev, round by round

66 cases, three per category, the same for all. Tuned on these: too good.

| Round | Decision | Duplicates | Stale | Lost | Answers |
|---|---|---|---|---|---|
| Embedding add-only | 37.1 % | 14.5 % | 88.0 % | 3.7 % | 81.7 % |
| Append-only | 37.1 % | 14.5 % | 88.0 % | 3.7 % | 79.3 % |
| r0: first engine (with claim ids) | 78.6 % | 3.6 % | 12.0 % | 23.1 % | 73.2 % |
| r4: answer format, undated texts, both prompts, last facts as context, threshold | 92.9 % | 3.6 % | 4.0 % | 1.5 % | 95.1 % |
| r6: a detail grows its line, claims of one source, ended facts in recall | 92.9 % | 0.9 % | 4.0 % | 2.2 % | 97.6 % |
| r7: language of the text is named, old contradictions go to History | 97.1 % | 0.9 % | 0.0 % | 0.0 % | 100 % |
| r9: small remarks left out, all claims of a batch as candidates | 95.7 % | 0.9 % | 0.0 % | 0.7 % | 98.8 % |
| r10 = final: r9 without its two mistakes, 16 claims per call | 95.7 % | 0.9 % | 0.0 % | 0.7 % | 98.8 % |

r4 holds several changes, so the effect of each one is not known. From r6 on the
steps are within the noise of 66 cases.

`long` found what the small cases can not show. In r9 it lost 11 of 77 facts:
the prompt dropped trips, and `outdated` ended facts without a link ("lives in
X" ended the rent). Now only candidates of a claim can become outdated.

| `long`, 320 sources, 8 months | One by one | Bulk import |
|---|---|---|
| Lookup recall@1 / @3 / @8 | 90.9 / 100 / 100 % | - |
| Decision accuracy | 87.4 % (230) | - |
| Lost | 0 of 77 | 0 of 77 |
| Stale | 4 of 25 | 1 of 25 |
| Duplicates | 6 of 52 | 6 of 52 |
| Answers | 51 of 53 | 53 of 53 |

Read by hand: two of the four stale lines are true events of the past ("was at
the gym on 21 January"). Most "duplicates" are other statements about the same
person ("Renate called"); one of the six in the bulk run says the same twice.

## Models

44 dev cases, only the model inside the memory changes.

| Model | Decision | Stale | Lost | Answers | Tokens per source | Cost, upper limit |
|---|---|---|---|---|---|---|
| `deepseek-v4.1-flash-1017` | see r10 | | | | 2,376 | - |
| `deepseek-v4.1-flash-1214` | 97.8 % | 0 % | 0 % | 100 % | 2,361 | 0.25 EUR |
| `glm-5.3-flash` | 97.8 % | 5.6 % | 1.1 % | 96.4 % | 4,130 | 0.33 EUR |

Case by case no difference is clear. The default stays 1017: all numbers here
are from it. 1214 is as good on these cases, and its cheapest provider asks a
fifth for the output (0.10, not 0.50 EUR per million). GLM ignores
`reasoning_effort: none` and uses 1.7 times the tokens. Seconds were not
compared: the runs waited for the rate limit. For 1017, one case at a time and
without the cache: 5.0 s per source in the middle, 15.9 s on average (the average
has waits for the limit), 2.9 requests.

## Import estimate

Measured with `ingest_many`: 320 short sources took 94 requests, 230,000 tokens and
7 minutes; a dense summary of 10 pages (246 facts, none lost) took 37 requests,
134,000 tokens and 4 minutes.

| | 200-page summary ZIP | 3,000 chats |
|---|---|---|
| How | 20 times the 10 pages | partly assumed: 1,000 to 2,000 characters of the user and 2 facts per chat |
| Requests | about 740 | 900 to 1,600 |
| Time at 12 / 16 requests per minute | 1.0 / 0.8 h | 1.3 to 2.2 / 1 to 1.7 h |
| Cost, cheapest provider | 0.35 EUR | about 0.5 EUR |
| Cost, middle price | 0.9 EUR | about 1.5 EUR |
| Cost, dearest provider | 5.4 EUR | about 9 EUR |

The API takes the cheapest healthy provider when none is named. The host lets
background work use 16 of its 20 requests per minute. 25 facts per page is a lot;
running text needs less. Long chats need more than the table says.

## Forget guard (dev pairs)

| Limit | Before | Now | Missed | Wrong |
|---|---|---|---|---|
| `SAME_SCORE` | 0.75: 0 of 13 missed, 3 of 19 wrong | 0.80 | 1 of 13 (cosine 0.79, German to English) | 0 of 19 |
| `KNOWN_SCORE` | 0.70: 4 of 8 missed, 6 of 12 wrong | 0.75 | 5 of 8 | 3 of 12 |

The word rule now ignores "Nutzers", decides alone only at 80 % common words, and
else leaves it to the vectors. "Paula", "allergic to dogs" and "a dog named Rex"
stay. `KNOWN_SCORE` has no good value: "works in Bremen" (0.94) is nearer to
"lives in Bremen" than "moved to Trier" (0.51). It only decides what recall shows
during the takeover. The held-out pairs were not run.

## What still fails

- **Stale after a spoken correction** on held_out (4 of 6). The largest open point.
- **Facts that depend on a change.** "15 minutes to work" ends after a move only
  when the search shows it. Its cosine to the move is 0.31. In a small case it is
  among the candidates, in a large memory it is not. In a bulk import, when both
  are in one batch, 4 of 25 stayed stale on dev.
- **A fact inside another sentence**: "an appointment with my dentist, Dr Haines"
  makes no conflict with "my dentist is Dr Moreau".
- **The value before last** ("what was the rent before?") on `long`.
- Small remarks are filed as events ("Renate called").

## The first run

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

### Causes of the first run

| Cause | Seen in | Fix | Measured in round |
|---|---|---|---|
| 1. The model wrote the claim text, not its id, in `claim`: each decision became `new` | all decisions | `claim_id` with short names (`c1`, `f3`); a wrong id falls back to the order | before r0 |
| 2. The JSON schema stood in the prompt and the model copied it back as its answer: the source stayed pending | 8 answers; most lost facts, 5 of 6 file summaries | an example of the answer instead of the schema (`adapters.with_shape`) | r4 |
| 3. The event date was the day of the appointment, so the order of two facts was wrong | thesis, birthday | prompt; code cuts a date after the source to the day of the source | r4 |
| 4. `replace` where two people or papers disagree; `conflict` for an old chat that came late | contradiction, import order | new decision prompt | r4 |
| 5. A short correction ("no, the sixteenth") had no context | speech errors | the user's last 6 facts of 14 days go into the extraction as context | r4 |
| 6. Uncertain or reported statements, codes and list items were left out | several | extraction prompt | r4 |
| 7. The recall threshold 0.45 cut right answers (right lines from 0.32) | about 8 questions | 0.35; "in February", "2024" and past verbs also search History | r4 |
| 8. One claim put another claim of its own source into History | back again | code rule | r4 |

Threshold: on dev the right line had a cosine from 0.32 up. The best wrong line
for a question without an answer had 0.29 to 0.72. So no threshold separates
"known" from "unknown"; the reader must say it. 0.35 only cuts other subjects.
It still needs the check on a large index.

## Labels and grader

Changed on dev because they were wrong. Labels of older held-out cases were not
changed; the rules of the grader hold for all memories and both splits.

- Two lines from one source count as doubled only with 80 % common words.
- An answer that names the right value and also the old one goes to the judge.
  Before, "Northfold now, Tidewater was closed" counted as wrong.
- `unopened_file-02`, `update-02`, `update-04`, `same_name-02`, `speech_errors-07`,
  `dependent_change-07`, `multi_session-06`, `standing_instruction-01`: a right
  line or answer did not match, or a line about the past counted as stale.
- New cases with errors of their author: `back_again-01`, `-02`, `-04`,
  `edit_then_note-01`, `-04`, `summary_import-02`, `-04`, `-06`.

42 cases are new (`back_again`, `upkeep`, `forgotten`, `edit_then_note`,
`summary_import`). The person who tuned wrote them and saw some older held-out
texts in the authoring files, so `held_out` is not fully blind. It has now been
used once. After more tuning it needs new cases.

## Cost

Upper limit: the dearest provider is counted. At middle prices it is a fraction.

| | EUR |
|---|---|
| First runs until the ban | 0.85 |
| Checks of the live path, rounds r6 to r10, `long` in bulk | 5.48 |
| Plan, stage dev | 2.34 |
| Plan, stage final | 0.85 |
| Total | 9.5 of 10 |

## Incident 2026-12-22 04:38

The account token expired before the host renewed it. The runner sent several
calls at the same time and each got a 401. CrowdSec on dps banned the home
address for 36 h. The host's own calls then got 403, and each group of 403
answers starts a new ban. The runner now waits for a valid token, has at most
4 calls in flight and stops at the first 403.

The second day had no 401 and no 403. The runner waited for each renewal.
