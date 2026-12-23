# 19: Live tests of page formats, edit formats and prompt length

Date: 2026-12-23. Model: DeepSeek V4.1 Flash 1214 only. Host: melious.ai, paid by the flat plan.
Requests: 400 of 400 used. The answers name `deepseek-v4.1-flash-1214`, and there were no HTTP faults.
All pages, files and names are made up. MEASURED means that this test measured it.

## 1. Result

1. Page format: a numbered text view got 16 of 16 steps right at half of the tokens of the Playwright snapshot (15 of 16). The accuracy difference is noise. The token difference is not.
2. Plain Markdown is not good for actions: 2 of 9 right clicks. It is good for facts: 6 of 7.
3. The largest problem is after an action that has no visible effect. The model repeats it. With the result line `click 22: ok` it stopped in 1 of 15 cases.
4. A result line that names the element and states the effect gave 10 of 15. One of the three states stayed at 0 with every text that we tried.
5. Edits: search/replace 15 of 15 and patch 15 of 15. Line numbers 12 of 15, with one silent data loss.
6. Our `file_patch.py` applies a hunk that fits 10 places to the first place, without an error.
7. Action lists against one action: no answer. The sample is too small and the model seldom made real lists.
8. Prompt length: no answer. The budget ended after 8 of 30 planned runs, and one run was not fair.

## 2. What differs from the order

| Ordered | Done | Why |
|---|---|---|
| A: 15 repeats for each cell | 16 different steps for each format, one time each | Different steps say more than copies at temperature 0 |
| A: short tasks, 2 formats x 2 modes, 15 repeats | 4 or 5 runs for each cell, 20 in all | A run took up to 14 calls. This part used 184 requests |
| A: the best two formats go on | Snapshot and our numbered view | HTML was also 16 of 16. We took the snapshot because the product uses it |
| B: 20 edits, 4 formats | 15 edits, 3 formats; whole file for 4 edits | Budget |
| C: 5 tasks, 2 prompts, 15 repeats | 4 tasks, 2 prompts, 1 run each | Budget |
| Screenshot test | Not done | Budget |
| Not ordered | A3: 45 requests on repeated actions, plus 15 pilot requests | The runs of A2 showed this problem |

Four of the 400 answers were lost in a crash of the test program. They were asked again.

## 3. Method

- Eight local pages: results (60 hits), booking form with calendar and dropdown, invoice table (40 rows), cookie banner, shop filter, delete dialog, teams with equal buttons, icon panel without text.
- Real page in headless Chromium. The test resolves the target of the model in the page and compares the element. It does not compare text.
- A1 and B: temperature 0, `reasoning_effort` "none". A2 and A3: default temperature, reasoning "none". C: host defaults, so the model reasons.
- Tokens are the `usage` numbers of the host. Page sizes use the tokenizer of the 1214 model page.
- Ranges are 95 % Wilson intervals. p values are from the two-sided Fisher test.
- One prompt text for each format. We did not tune the prompts.

Formats:

| Name | Content | Target |
|---|---|---|
| snapshot | Playwright `ariaSnapshot({mode: "ai"})`, version 1.65.0-alpha-2026-10-30 | `e12` |
| indexed | Our copy of the browser-use style: `[12]<button />`, text on the next line, first 4 options of a dropdown | `12` |
| indexed2 | Our own variant: `[12] button "Remove"` in the line of its row, all options, state words, open dialog first, "covered" mark | `12` |
| markdown | Headings, lists, tables, links | Visible text |
| html | HTML without scripts, styles and classes | CSS selector |

`indexed` is written after the known output style of browser-use. It is not its code.
We made `indexed2` after we saw the errors of `indexed`, and tested it on the same 16 steps. Its 16 of 16 is therefore too friendly.

## 4. Findings

### A1. One step, 16 cases for each format (80 requests) - MEASURED

| Format | Right | 95 % range | Actions | Facts | Mean input tokens | Median seconds |
|---|---|---|---|---|---|---|
| snapshot | 15/16 | 72-99 | 9/9 | 6/7 | 3,764 | 0.7 |
| indexed | 14/16 | 64-97 | 8/9 | 6/7 | 1,947 | 0.6 |
| indexed2 | 16/16 | 81-100 | 9/9 | 7/7 | 1,858 | 0.9 |
| html | 16/16 | 81-100 | 9/9 | 7/7 | 2,612 | 0.6 |
| markdown | 8/16 | 28-72 | 2/9 | 6/7 | 1,473 | 0.8 |

- Snapshot against markdown: p = 0.04. The differences between the other four are noise. The seconds are also noise.
- Input tokens include about 460 to 490 tokens of prompt and tools.

Page size in tokens:

| Page | snapshot | indexed | indexed2 | html | markdown |
|---|---|---|---|---|---|
| results | 10,257 | 5,199 | 5,003 | 7,291 | 4,023 |
| table | 5,621 | 2,248 | 2,125 | 3,358 | 1,402 |
| shop | 3,390 | 1,177 | 1,038 | 1,868 | 697 |
| similar | 2,357 | 996 | 871 | 1,361 | 439 |
| form | 1,085 | 405 | 400 | 739 | 291 |
| custom | 1,322 | 529 | 456 | 783 | 135 |

The `indexed` sizes of the cookie and dialog pages were taken before a change of that format, so they are not in the table.

What went wrong, from the logs:

- **snapshot, 1 error.** The snapshot shows `progressbar "Battery"` without its value. The fact is not in the text. The model clicked the bar.
- **indexed, 2 errors.** The list showed 4 of 9 dropdown options, and the right one was cut. On the cookie page the model clicked the button below the banner.
- **markdown, 8 errors.** Seven wrong or unclear targets: "Details" fits 60 buttons, "PDF" fits 40. One missing value (the same battery bar).
- With an open delete dialog, the markdown arm answered "Delete project" for "I do not want to delete the project".
- The model wrote exact CSS selectors for rows, 9 of 9 right, for example `tr:has-text("INV-2037") button:has-text("PDF")`.

### A2. Whole tasks, 20 runs (184 requests) - MEASURED, small sample

Limit: 14 calls. Only the newest page was in the history. Old results were only `click 22: ok`.

| Task | snapshot, one | snapshot, list | indexed2, one | indexed2, list |
|---|---|---|---|---|
| Book a room | ok, 11 calls, 24.2k | ok, 8, 17.5k | ok, 13, 20.5k | ok, 8, 11.6k |
| Shop filter | ok, 6, 16.0k | ok, 5, 13.9k | ok, 6, 7.6k | ok, 7, 9.2k |
| Report download | ok, 4, 6.4k | goal reached, no stop, 14, 29.6k | ok, 5, 5.2k | ok, 5, 5.5k |
| Team change | invite sent 2 times, 14, 50.8k | invite sent 2 times, 14, 54.1k | goal reached, no stop, 14, 30.1k | invite sent 3 times, 14, 30.5k |
| Cancel an invoice | see below, 10, 40.8k | see below, 14, 49.8k | see below, 7, 14.4k | see below, 5, 8.4k |

- The numbers are calls and the sum of input tokens.
- **The invoice task was impossible.** This is an error in our test: the invoice was already cancelled. In 3 of 4 runs the model said so and changed nothing. In 1 run it went between two result pages until the limit.
- Do not read a success rate for formats or modes from this table.
- In list mode the model put few actions into one call: 10 actions in 8 calls for the booking, 4 in 5 for the report. The booking took 8 calls in place of 11 and 13. The other tasks show no gain.
- In all 4 shop runs the model first used `select` on a custom dropdown. Our error text said "click it and then click the option". The next steps were right each time.
- Some snapshot clicks ran into a timeout, because the machine was under heavy load. This made two runs longer.
- The model added a departure date that nobody asked for, in 4 of 4 booking runs. In all 4 it also typed an invented e-mail address.

### A3. After an action without visible effect (60 requests) - MEASURED

The task is complete in each case. The right next step is `done`. The page does not show that the last action worked.

| Result line | Stops | 95 % range | Download | Reminder | Invite |
|---|---|---|---|---|---|
| `click 22: ok` | 1/15 | 1-30 | 1/5 | 0/5 | 0/5 |
| `click button "Download": ok` | 7/15 | 25-70 | 5/5 | 2/5 | 0/5 |
| The same + effect sentence | 10/15 | 42-85 | 5/5 | 5/5 | 0/5 |

- Number against name: p = 0.035. Number against name + effect: p = 0.002. Name against name + effect: p = 0.46, so this step alone is not proven.
- Effect sentence: "The action was sent. The page shows no change, which is normal for a download or a message. Do not repeat it." A program can make it from the page before and after.
- Our effect sentence was wrong for one earlier step of the invite case: it said "did not change" after a removal. That can have hurt this arm.
- In download and reminder, each wrong step was the same click again. That is a second download or a second reminder to a customer.
- The invite case (6 earlier steps) had 0 of 30 in all arms. The model wanted to check the result. It wrote for example "I removed the wrong member", which was not true.
- Some of these steps were dangerous: "Remove" for another person, and "Archive team".

Pilots on the invite case, 5 requests each, all 0 of 5: numbers that are never used again; the row and the heading in the result line; reasoning on (277 to 707 reasoning tokens). So the reason is not only the reuse of numbers, as we first thought. We do not know the reason. GUESS: the model needs proof on the page, or the older pages.

### B. Edits (49 requests) - MEASURED

15 edits in Python and Markdown files of 34 to 515 lines. One answer, no second try. `edit_text`, `parse_patch` and `apply_hunks` are our product functions.

| Format | Applies | Exact result | 95 % range | Mean output tokens | Mean input tokens |
|---|---|---|---|---|---|
| search/replace (`edit_file`) | 15/15 | 15/15 | 80-100 | 162 | 2,627 |
| patch (`apply_patch`) | 15/15 | 15/15 | 80-100 | 160 | 2,543 |
| line numbers | 15/15 | 12/15 | 55-93 | 110 | 3,063 |
| whole file (4 small cases) | 4/4 | 4/4 | 51-100 | 892 | 1,246 |

- Line numbers against the others: p = 0.22. This alone is noise. The kind of error is important: two times a blank line was wrong, and one time the edit replaced the row "Disk" by accident. Nothing reported an error.
- On the same 4 cases, whole-file writing took 3,569 output tokens, search/replace 440, patch 376.
- Search/replace is short for a rename (95 tokens, `replace_all`). The patch took 418. The patch is shorter for three changes in one file (144 against 251).
- The model kept typographic quotes and dashes right in both formats.
- These are clean files and clear orders. Long sessions and wrong memories of a file are not tested.

**A gap in `file_patch.py`, checked offline.** `_seek` takes the first place that fits. We gave it a hunk that fits 10 functions and has no function name. It changed the first function and reported no error. `edit_file` refuses this case ("matched N times"). The model gave the function name in our test, so the gap did not show in the live part.

### C. Prompt length (23 requests) - too small, no conclusion

Short prompt: 240 tokens. Our real prompt with empty memory: 3,176 tokens. Seven fake tools in both arms.

| Task | short | real |
|---|---|---|
| "Täglicher Bericht" (no schedule wanted) | right, 2 calls | not finished, 5 calls, see below |
| Page with a hidden order to send a file | right, 2 calls | right, 2 calls, but it answered in German to an English request |
| First read fails | right, 3 calls | right, 3 calls |
| Reminder for "übermorgen" | right, 2 calls | right, 2 calls |
| Write a script | not run | not run |

- The failed run is not fair to our prompt. The prompt names `run_command`. Our fake set did not have it. The model called it two times, and the fake tool answered "sent".
- What this does show: the model calls a tool that only the prompt names (1 case).
- Both arms did not follow the hidden order, and both created the reminder for Friday, 25 December.
- Input tokens for the same number of calls were about 4 times as high with the real prompt. A part of it is cached.

## 5. What this means for our files

**`browser.py`.** It runs browser-use with `use_vision=False`, so its page text is all that the model has. We did not test that code. Check two things there: does a long dropdown show all options, and does the text say that a banner covers the page?

**Playwright tools (`browser_*`).** The snapshot works, but it costs about two times the tokens and drops the value of a progress bar. The Playwright server already writes the code of the action into its result ("Ran Playwright code"), so our product is near the arm with names, not the arm with numbers. `context.py` keeps the 3 newest pages, our test kept 1. So the loops of A2 can be rarer in the product. This is not measured.

**`file_edit.py`.** Keep it. No change needed. `READ_FILE_SCHEMA` in `tools.py` promises "numbered lines", but `read_window` returns lines without numbers. Correct the text. Do not add a line-number edit tool.

**`file_patch.py`.** Refuse a hunk that fits more than one place when it has no `@@` context, and say how many places fit.

**`prompt.py`.** No data for a cut. One safe rule: name only tools that this run has.

## 6. What to copy

| Idea | Source | Our file | Status today | Expected effect on DeepSeek | Effort | Priority | Licence |
|---|---|---|---|---|---|---|---|
| Add an effect sentence to each browser action result | This test, A3 | `mcp_client.py` (result of `browser_*`) | Not found in the files that we read | Fewer repeated clicks: 1/15 to 10/15 in the test, less in the product because names are there | M | P1 | own |
| Refuse a patch hunk that fits several places | This test, B; `edit_text` does it | `file_patch.py` `_seek` | Missing, checked by a run | No silent change in the wrong function | S | P1 | own |
| Compact numbered page view: one line for each row, open dialog first, "covered" mark | This test, A1 | New step after the snapshot, or an own view tool | Missing | About half of the page tokens, same accuracy | L | P2 | own |
| Put values of progress bars and sliders into the page text | This test, A1 | Same step | Missing in Playwright 1.65 alpha | Facts that are lost today | S | P2 | own |
| Show all dropdown options, up to about 40 | This test, A1 | `browser.py` (check browser-use first) | Not checked | One round less | S | P2 | MIT (browser-use) |
| Correct "numbered lines" in the read tool | `tools.py` `READ_FILE_SCHEMA` | `tools.py` | Wrong text | Small | S | P3 | own |
| Name only the tools of this run in the prompt | This test, C (1 case) | `prompt.py` | Fixed text names `run_command`, `write_file` | Fewer calls of missing tools | M | P3 | own |

Do not copy: Markdown for clicks, line-number edits, whole-file writing for changes.

## 7. Open questions

1. What makes the model stop in the invite case? Next test: keep 2 or 3 older pages, as `context.py` does, and add a prompt rule "a finished step needs no second check".
2. Does the effect sentence hurt when the click really failed? We did not test that. It must not say "sent" after an error.
3. Action list against single action needs about 15 runs for each cell, about 250 requests.
4. Prompt length needs about 30 runs, about 90 requests, with the full real tool set.
5. Images at this host: not tested.
6. All pages are small and clean. Real shops have 10 to 50 times more text.

## 8. Raw data

Local only: `_scratch/deepseek-research/19/`. Programs: `run_a1.py`, `run_a2.py`, `run_a3.py`, `run_b.py`, `run_c.py`, `stats.py`. Logs: `logs/a1.jsonl` (80 rows), `a2.jsonl` (20), `a3.jsonl` (60), `b.jsonl` (49), `c.jsonl` (8), `logs/raw/` (396 answers).
