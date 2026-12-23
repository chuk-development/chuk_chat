# 14 Browser agents, read as code

Date of all checks: 2026-12-23. Model that we optimise for: DeepSeek V4.1 Flash 1214.
Marks: MEASURED, DOCUMENTED (code or official docs), REPORTED, GUESS. Benchmark numbers and vision are in report 15.
`RT` = `agents/runtime/src/chuk_agents_runtime`, `EX` = `agents/executor/src/chuk_agents_executor`.
My scripts and raw output: `_scratch/deepseek-research/14/`.

## 1. Result

1. **Saved logins and cards cannot be filled today.** The vaults read and send `ref`. Our pinned Playwright MCP names this field `target`.
   The guard refuses each fill. MEASURED. Fix this first (S).
2. **The model is nearly blind on real pages.** We keep the first 6,000 characters of a page tree. On six real pages this shows 6 % to 39 % of
   the controls. MEASURED.
3. **Each step costs two model rounds.** A click answers with a link to a file, not with the page. A fill answers with no page state. MEASURED.
4. A compact outline of the same trees needs 57 % to 78 % fewer tokens and keeps all controls. MEASURED on 8 pages with my prototype.
5. The field moved in 2026. browser-use, Stagehand and nanobrowser were rewritten. browser-use 1.0 and Stagehand v4 now offer one code tool or
   three tools. The numbered DOM dump with a fixed action list is gone. DOCUMENTED.
6. Design: four tools (`browser_open`, `browser_look`, `browser_act`, `browser_script`) as a Python layer over the Playwright MCP that we have.
   Their schemas cost 814 tokens. The 25 tools of today cost 5,160. MEASURED.
7. No browser task was run on 1214 for this report. Section 6 names the test that must decide.

## 2. How ours works today

- The browser is `@playwright/mcp@0.0.85`, 25 tools, prefix `mcp__playwright__` (`agents/toolset.toml`,
  `agents/host/src/chuk_agents_host/data/playwright_mcp_tools.json`). All tools are deferred behind `search_tools`. DOCUMENTED.
- `RT/browser.py` (`browser_task`) is written for browser-use 0.13.7. It uses `flash_mode`, `max_history_items`, `max_failures`.
  Version 1.0 ignores or refuses these (their `MIGRATING.md`). `agents/runtime/pyproject.toml:28-40` says that the package cannot be
  installed next to our `mcp>=2`. So this tool has no future in its present form. DOCUMENTED.
- `RT/mcp_client.py:92` and `:2807`: one browser result is cut at 6,000 characters, from the top, before any spill. Nothing stores the rest.
- `RT/context.py::_fold_browser_results`: the newest 3 results stay, older ones are cut to 150 tokens, in blocks of 5.
- Good parts that must stay: takeover by the user (`RT/takeover.py`), vault placeholders with an origin check, approval class `browser_act`,
  untrusted marking, headed Chrome with a clean fingerprint (`agents/sandbox/docker/browser-mcp.sh`), `--no-webmcp`.

### 2.1 Defect: the vaults use the old field name. MEASURED

- `RT/login_vault.py:454` reads `container.get("ref")`, and `:573` sends `"ref": ref`. `RT/vault.py:703` and `:774` do the same for cards.
- The tool list of 0.0.85 has `target` in `browser_type`, `browser_evaluate` and in the fields of `browser_fill_form`. No tool has `ref`.
- Test with our own guard and a fake server: `{"ref": "e7"}` fills. `{"target": "e7"}` answers "the target field could not be checked (no
  element ref ...)". Nothing is sent. (`vault_proof.py`, `vault_proof.log`. I ran this for the login vault. For cards I only read the code.)
- Test with a real Playwright MCP 0.0.84: `browser_evaluate` with `ref` gives `TypeError: Cannot read properties of undefined`. With `target` it
  works (`actflow.log`). So both places need the change.
- It fails closed: no secret leaks. The unit tests pass because their fake server uses `ref`.
- Fix: accept `target`, then `ref`. Send `target`. Add a test that reads the field name from `playwright_mcp_tools.json`.

### 2.2 What the model sees today. MEASURED

Playwright MCP 0.0.84 (one version older than our pin), headless Chrome, public pages, DeepSeek tokenizer.
"Outline" is my prototype `outline.py` on the same tree.

| Page | Tree: characters / tokens | Controls | Shown today (first 6,000) | Outline tokens | Controls in a 12,000 character outline |
|---|---|---|---|---|---|
| Hacker News | 42,479 / 11,159 | 197 | 30 | 2,477 | 197 |
| Wikipedia "Web browser" | 137,268 / 39,196 | 508 | 33 | 16,989 | 210 |
| GitHub issue list | 41,927 / 11,295 | 147 | 28 | 3,804 | 138 |
| IKEA product list | 159,648 / 47,713 | 433 | 30 | 16,359 | 162 |
| tagesschau.de | 79,140 / 21,988 | 111 | 20 | 5,800 | 74 |
| bahn.de | 14,087 / 4,375 | 59 | 23 | 1,205 | 59 |
| Selenium test form | 2,467 / 731 | 17 | 17 | 283 | 17 |
| httpbin form | 1,792 / 605 | 13 | 13 | 185 | 13 |

- The first 6,000 characters are mostly header and menu. On long pages the content is missing.
- MDN and booking.com gave no usable tree in my run (time-out, empty page). The PC was overloaded (load above 80).
- Report 07 measured the same effect on three pages with another format.

Answers of actions (`actflow.log`, `measure_run1.log`):

| Call | Answer | What is missing |
|---|---|---|
| `browser_navigate` | 80 to 145 tokens, URL, title, link to a `.yml` file | the page |
| `browser_click` | 87 to 169 tokens, link to a file | the page |
| `browser_type`, `browser_fill_form` | 31 and 48 tokens, the Playwright code | every page state, for example a form error |
| click on an old ref | "Ref e13 not found in the current page snapshot. Try capturing new snapshot." | nothing, this is good |

## 3. The frameworks

Commits: browser-use 68dd14f (12-16), stagehand 1674d6c (12-22), agent-browser 4afc37c (12-21), playwright fc76d16 (12-22),
chrome-devtools-mcp 20ad16d (12-23), skyvern f6b0535 (12-23), nanobrowser 09ffdf4 (12-04), browse 790318f (12-23), jev-ultrafast 86e0096 (11-29).
All statements in this section are DOCUMENTED (read in the code) if there is no other mark.

### 3.1 What the model gets per step

| Framework | Page format | Cut on a large page | After an action |
|---|---|---|---|
| Playwright MCP, newest | YAML tree, `button "Save" [ref=e12]`, all roles | no cut. Options: `target`, `depth`, `browser_find` (grep with parents) | link to a file. From 0.0.87 also a diff, at most 4,000 characters |
| browser-use 1.0, default | nothing automatic. The model writes Python and reads the AX tree or the DOM | 12,000 characters per cell, rest in a file | what the code prints |
| browser-use 1.0, `ultrafast` | flat list `[812] textbox "Where to?" = "Zurich" focused`, `## heading`, text. `*` marks new ids | 3,000 characters: first 80 %, last 20 % | state printed once after each cell |
| Stagehand v4 | tree `[1-42] button: Save` | no cut in the tool | `{completed, url}` |
| agent-browser | tree, `-i` = controls only, hints for nameless icons | optional limit | `--observe`: full, unchanged or delta, plus failed requests |
| chrome-devtools-mcp | AX tree with `uid=` | no cut | "Successfully clicked". Snapshot only with `includeSnapshot` |
| nanobrowser | outline `[e12] button "Save" (disabled)`, repeated text dropped | 30,000 characters, lines far from the visible part go first, states what is missing | receipt plus diff |
| browse (opencode) | compact outline, scope = open dialog, else `<main>` | 80 lines, important ones first, `find` | JSON: what changed, dialog, new tab, bot check |
| Skyvern Task V3 | `ref=N` list of visible controls. Page text by another tool | 20,000 characters per HTML read, then `offset` | up to 300 characters of new page text |

- Only nanobrowser and browser-use `ultrafast` give an action and its result in one round by default.
- A comment in browser-use says why `ultrafast` exists: Google Flights 0 of 3 in the default mode, 3 of 3 with ids and auto state, on their
  small model `gpt-6-luna` (`browser_use/agent/service.py:313`). REPORTED, tiny sample, not DeepSeek. It is still the best hint for a Flash model.

### 3.2 Actions and schemas

- **One code tool.** browser-use 1.0: `python(code)`, `finish`, `finish_from_repl(expression)`. The last one delivers a variable, so the
  model does not write long data again.
- **Three tools.** Stagehand v4 `run` takes `code` or `actions[]`, plus `snapshot` and `screenshot`
  (`packages/integrations/core/src/facade/contract.ts`). They removed a top-level `oneOf`, because MCP clients refuse it. The schema repeats
  "use op, never kind; use id, never ref". So models mix up field names.
- **Many tools.** Playwright MCP 25, nanobrowser 17 plus helper tools, browse 16 page tools plus `execute` (JavaScript over all tools).
- **Forms.** nanobrowser `fill_form` sets fields in order, stops at the first error, reads each value back, then can submit.
- **Second model for extraction.** Of the clones that I read, only Stagehand `extract` does this for page data, with two calls per read. browser-use dropped it. Report 15
  has numbers against such filters (14 to 106 s per page).

### 3.3 Element references

- **Stable ids.** Playwright and agent-browser keep a ref while the element lives. browser-use and Stagehand use the browser's node id.
- **Stale refs.** All fail closed. agent-browser repairs a stale ref only when role and name match exactly one element. It refuses when the
  snapshot had several (`cli/src/native/element.rs:1589`). nanobrowser stops the rest of a batch when the diff removed the next target.
- **Covered elements.** browser-use tests the click point. It scrolls the element to the centre once, then answers `Target covered by [88] dialog
  "Cookies"; nothing was clicked` (`ax.py`, `_point`). The model then knows what to close. Playwright waits for its time-out.
- **Frames.** All good ones put iframe content below its iframe line. browse limits this to 8 frames and 3 levels.
- **Dropdowns.** Native `<select>`: set the value in the page and send `input` and `change`. An unknown option returns up to 40 real options
  (`ax.py`, `SELECT_JS`). Custom lists: click, look, click.
- **Dates.** Native date fields take the ISO form by script. Text fields: type all but the last character as text, and the last one as a real
  key, because date pickers listen to keys (`ax.py`, `type`). Then read the field again and report a difference.
- **Upload.** Never click a file input. Set the file on it. browser-use also lists hidden file inputs.
- **Download.** The start of a download is not a finished file. nanobrowser says this in the prompt. Playwright reports start and end.
- **Dialogs.** browser-use accepts all of them and prints the text. nanobrowser and Playwright make them a step. For purchases the second way
  is safer.
- **Canvas.** No tree shows it. All use a screenshot (report 15).

### 3.4 Loop

- **Old page states.** Three ways:
  - browser-use removes old screenshots only after 20, then all but 2. A cut on each step had destroyed the prompt cache: 27.8M input tokens,
    1.6M cached (`agent/loop.py`, `PRUNE_IMAGES_AT`). MEASURED by them.
  - Skyvern keeps text reads until 40,000 characters, then cuts once down to 20,000 ("epoch"). The short "what changed" text always stays.
    A second read with the same bytes becomes one line (`taskv3/loop.py`, `_PerceptionStore`).
  - nanobrowser replaces old outlines only near the context limit, keeps the newest one per tab and **all receipts** (`src/agent/elision.ts`).
- **Loop detection.** nanobrowser: same call and result 3 times in 6 calls = note; no effect on the same target 2 times = note, 3 times = stop;
  5 errors in a row = stop (`src/agent/guards.ts`). Skyvern: same action 3 times = note, 8 = stop. Page unchanged for 8 rounds = note.
  They warn that a lower stop value had no evidence. Our guard (`RT/loop.py:524`) counts only identical calls in a row. It misses "click A, look,
  click A, look".
- **Final check.** nanobrowser has "verification debt": an action without a seen effect blocks `done(success)` until the model looks again
  (`src/agent/completion.ts`). It is code, no model call. browser-use runs a judge after the run. Ours: `RT/answer_check.py` is a model
  that checks the answer text. It does not know if a click had an effect.
- **Planner.** None of the new versions has a separate planner. nanobrowser removed its planner and navigator pair.
- **Budget end.** browser-use reserves one last turn (90 % of the time) in which only the finish tools run.
- **Waiting.** Wait for the requests that the action started, then for a quiet DOM. Limits: agent-browser 1.5 s, browser-use 0.8 s after an
  action and 3 s for a look, nanobrowser 1.5 s, browse 1 s. Playwright waits 500 ms, then up to 5 s, then 500 ms again. No one uses `networkidle`.

### 3.5 DeepSeek support

- **Skyvern** runs `deepseek-v4-flash` without vision. The answer cap is 65,536 tokens, and reasoning gets 49,152 of it. On the Cloudflare host 20 %
  of the calls ignored both caps (up to 131K reasoning tokens, empty answer), against 0.5 % elsewhere, so they exclude this host
  (`skyvern/forge/sdk/api/llm/config_registry.py:57-90`). MEASURED by them, V4 Flash, not 1214.
- **browser-use**: DeepSeek with thinking refuses a forced `tool_choice`. They ask again with `auto` and only the finish tools
  (`agent/loop.py:643`). One DeepSeek run ended at step 140 because it called a made-up tool `code` twice. Now an unknown tool is a normal error.
  The date suffix of that DeepSeek model is not given.
- **nanobrowser** has a DeepSeek provider. It marks V4.1 Flash on OpenRouter as "reasoning optional" (`src/llm/catalogue.ts:161`). No special prompt.
- **browse** can install itself into the DeepSeek Harness. The other clones have no code for DeepSeek browser control.
- Nobody publishes special browser prompts or a no-thinking mode for 1214. This is a gap.

### 3.6 Sign-in, captcha, bot checks, cookie banners

- Secrets: browser-use `type_secret(name, id)` with domain limits and TOTP. Stagehand `%name%` placeholders. agent-browser has an auth vault with
  an origin check. Our vault has the same idea plus a frame check. It is stronger, when it works (2.1).
- Person takes over: nanobrowser `ask_user(kind: takeover)`, browse `handoff`, ours `request_takeover`. Equal.
- Bot checks: browse detects them after each navigation by known frames and elements. Generic words count only on short pages. It waits for a
  passive check, then says "do not retry, hand over" (`rust/crates/browse-page/src/challenge.rs`). We only have a prompt line.
- Cookie banners: no framework has special code to close them. The "covered by" error is the working answer.

### 3.7 Newcomers

- **anomalyco/browse** (MIT, repository created 2026-10-27, by the opencode team): MCP server in Rust plus extension for the user's own Chrome. Best tool texts
  of all clones. Interesting for our own extension plan.
- **browser-use/jev-ultrafast** (MIT, September): one DOM snapshot in 107 lines of JavaScript. Now merged into browser-use as `ultrafast`.
- **lexmount/moli** (Apache-2.0): a new headless engine, not an agent. I did not read it.

### 3.8 Licences

Copy with notice: browser-use, Stagehand, browse, jev-ultrafast (MIT), Playwright, agent-browser, nanobrowser (Apache-2.0),
chrome-devtools-mcp (BSD-3, changed on 2026-12-17). **Skyvern is AGPL-3.0: ideas only, no code.**

## 4. Design for 1214

### 4.1 Where

A new module `RT/browser_tools.py`. It calls the existing Playwright MCP through `MCPManager.call`, so vault, takeover, approval and live view stay.
The 25 raw tools stay registered but hidden. No fork of Playwright and no second browser driver.

### 4.2 Tools (tested size: 161 + 185 + 340 + 128 = 814 tokens, `schemas.json`)

```text
browser_open(url?, action = open|new_tab|back|reload|tabs|switch|close, tab?)      -> outline
browser_look(find?, ref?, mode = outline|text|screenshot, offset?)                 -> outline, matches, or text
browser_act(steps[1..8]: {do, ref?, value?}, expect?)                              -> receipt per step + page change
   do = click|fill|select|check|uncheck|press|hover|scroll|upload|wait|dialog
browser_script(code: "async (page) => {...}")                                      -> JSON result + page change
```

- Loading one of the four loads all four. Short names, no `mcp__` prefix. Report 16 shows that today's names cannot be found.
- Report 18 measured no difference between flat, nested and action-field schemas on 1214. So a `steps` array is acceptable. It also saves rounds
  on hosts with weak support for parallel calls (report 02).
- `code` is a top-level string. DeepSeek writes those raw, without JSON escapes (report 02).
- `browser_script` maps to `browser_run_code_unsafe`. `page.locator('aria-ref=e12')` finds a ref (the selector engine is in the 0.0.85 bundle.
  I did not run it). It runs code in the server process, so it keeps the approval class and the vault block that `browser_run_code_unsafe` has today.
- Limits are in the schema (max 8 steps, enums). Report 18 found that this stops errors before they occur.

### 4.3 Page format

Real output of the prototype (Selenium form, 283 tokens instead of 731):

```text
# Web form
[e11] textbox "Text input"
[e17] textbox "Disabled input" (disabled)
[e24] combobox "Dropdown (select)" = "Open this select menu" options: Open this select menu | One | Two | Three
[e33] checkbox "Default checkbox"
[e40] button "Submit"
```

Rules:
1. Refs only on controls. Wrappers without a name disappear. Text that repeats a name is dropped. Neighbour text joins to one line.
2. States and values on the same line. A select shows its value and at most 5 options. Names stop at 120 characters.
3. No link addresses by default. `browser_look(ref=...)` shows them. With short addresses the outline grew by 0 % to 42 %. MEASURED.
4. Header: title, URL, tab number if there are several, scroll position, HTTP error, bot check, open dialog.
5. Page text stays inside our untrusted marks.

Size: 12,000 characters for a first look (about 2,900 to 3,600 tokens on long pages, MEASURED). Lines far from the visible part go first. This
needs no new server: `browser_snapshot(boxes: true)` gives positions. In my test all visible controls were kept: GitHub 62 of 62,
Wikipedia 76 of 76, Hacker News 133 of 133. Today's cut showed 29, 33 and 29 of them. MEASURED.
The last line says what is missing: `… 496 lines not shown. Use browser_look(find="...") or scroll.`
Store the full tree in the spill file, so nothing is lost.

### 4.4 What an action returns

```text
1 fill [e11] = "hello" ok (read back)
2 click [e40] "Submit" ok -> navigated https://.../submitted-form.html
expect "Received!": found
page: (new outline, or the lines that changed)
```

- The layer runs the steps, waits, takes one new tree and compares it with the last one that the model saw.
- **Diff or outline:** send the diff only if it is smaller than half of the new outline. Else send the new outline. MEASURED with real clicks:

| Click | New full tree | New outline | Diff | Send |
|---|---|---|---|---|
| Wikipedia "Main menu" | 39,814 | 17,145 | 215 | diff |
| Form checkbox | 690 | 288 | 29 | diff |
| GitHub "Labels" (page changes without a load) | 6,101 | 1,218 | 5,165 | outline |
| Hacker News "past" (new page) | 12,178 | 2,900 | 6,789 | outline |

- A failed step says if input was sent. `not sent, safe to retry` or `sent, look first`. Copy from nanobrowser `core/text.ts`, `errorLine`.
- A covered target names the element on top. Stop the batch on an error, a navigation, a dialog, or when the next ref is gone.
- An unknown select option returns the real options.
- `{{login:...}}` stays allowed only in `fill`. The step runs through the existing guard.

### 4.5 History rule

- Cut when the result enters, not later. With 1214 at $0.15 for new and $0.003 for cached input (DeepSeek price page), old text is cheap, and a
  changed prefix is expensive. Report 20 calculated that our fold (3 / 5 / 150) costs 18 % more at 30 rounds on such hosts.
- Old refs are safe in the history: Playwright refuses them (MEASURED, 2.2). So we do not need to remove old outlines at once.
- Fold once, late: start at about 100k tokens of context, then cut all page texts except the newest per tab, in one go.
- The fold keeps header and receipt lines and replaces only the page part: `[page text of <url> removed, look again]`. Today the first 150 tokens stay,
  which is mostly the site menu.

### 4.6 Loop rules (all in code, no model)

- Same step and same outcome 3 times in the last 6 browser calls: one advisory line.
- "No change" on the same element 2 times: a note with the reason. 3 times: the tool refuses this step until the page changes.
- 5 browser errors in a row: tell the model to take another way or to ask for the takeover.
- Verification debt: if the last page action had no seen effect or a missed `expect`, the final answer gets one refusal, "look at the page
  first". This fits before `RT/answer_check.py`.
- Bot check found: the result itself says `request_takeover(kind="captcha")`, and that a retry is not useful.

### 4.7 Prompt (short, one place)

"Open, read the outline, then act. Put all fields of a form in one browser_act call. The result shows what changed, so do not look again. Use
browser_look(find) on long pages. Use browser_script for loops over rows or pages, and return only the needed fields. Give `expect` for the step that
finishes the task." Remove the raw tool names from `RT/prompt.py:136` and `:170-177`.

### 4.8 Expected effect

- Rounds: today click plus look = 2 model rounds. New = 1. For a pure click path this halves the rounds. GUESS, by counting.
- Tokens for one GitHub-like look: 1,819 with 28 controls today, about 3,236 with nearly all controls new. So one look costs more, but a second look
  is mostly not needed.
- Report 04 has the nearest evidence: on V4.1 Flash 1017, compact snapshots gave 0.69x tokens with no clear change in success, and with browser
  programs 0.43x tokens and 0.62x requests (MiniMax paper, their harness). MEASURED by them, not for 1214 and not with our format.

## 5. What to copy

| # | Idea | Source | Our file | Status today (checked) | Expected effect | Effort | Prio | Licence |
|---|---|---|---|---|---|---|---|---|
| 1 | Vaults accept and send `target` | own finding, 2.1 | `RT/login_vault.py`, `RT/vault.py`, tests | BROKEN | saved logins work again | S | P1 | own |
| 2 | Compact outline, 12,000 characters, cut by distance, full tree in the spill | nanobrowser `core/perception/outline.ts`, `window.ts`; browser-use `ax.py` `state` | `RT/mcp_client.py` first, then `RT/browser_tools.py` | MISSING | sees the page, 57-78 % fewer tokens per tree | M | P1 | Apache-2.0, MIT |
| 3 | Action returns page change (diff or outline) | nanobrowser `diff.ts`; Playwright `snapshotDiff.ts` | new `RT/browser_tools.py` | MISSING | about half of the rounds in click paths | M | P1 | Apache-2.0 |
| 4 | Four tools instead of 25, `steps[]` | Stagehand `facade/contract.ts` | `RT/browser_tools.py`, `RT/tool_search.py`, `RT/action_policy.py` | MISSING | 814 instead of 5,160 tokens, forms in one round | M-L | P1 | MIT |
| 5 | Script tool named in the prompt, with return limit | browse `execute`, browser-use `python` | `RT/prompt.py`, `RT/browser_tools.py` | PART: raw tool exists, no prompt names it | fewer rounds in lists and result pages | S | P1 | idea |
| 6 | Covered-by error, real options on a wrong select, value read back | browser-use `ax.py` `_point`, `SELECT_JS`, `type` | `RT/browser_tools.py` | MISSING | fewer blind retries, cookie banners solved | M | P2 | MIT |
| 7 | Verification debt before the final answer | nanobrowser `src/agent/completion.ts` | `RT/loop.py`, next to `RT/answer_check.py` | MISSING | fewer false "done" | M | P2 | Apache-2.0 |
| 8 | Fold late, once, keep receipts | Skyvern (idea), nanobrowser `elision.ts` | `RT/context.py::_fold_browser_results` | WRONG RULE for 1/50 cache prices | cheaper long runs, keeps facts | S-M | P2 | idea / Apache-2.0 |
| 9 | Repeat and no-effect guard over a window | nanobrowser `guards.ts` | `RT/loop.py:524` | PART: identical calls in a row only | stops look-click loops | S | P2 | Apache-2.0 |
| 10 | Bot check detection with takeover hint | browse `challenge.rs` | `RT/browser_tools.py`, `RT/takeover.py` | PART: prompt line | no retry against a wall | S-M | P2 | MIT |
| 11 | `--codegen none` for the server | Playwright config | `agents/sandbox/docker/browser-mcp.sh`, `local_browser.py` | MISSING | 20-60 tokens less per action, no typed text in the echo | S | P2 | own config |
| 12 | Deliver a variable, do not write the data again | browser-use `finish_from_repl` | `browser_script` with a file result | MISSING | fewer output tokens and copy errors | S | P3 | idea |
| 13 | Remove `browser_task` or port it to 1.0 | browser-use `MIGRATING.md` | `RT/browser.py` | DEAD in the runtime environment | less code, no wrong tool | S | P3 | own |

Order: 1 at once. Then 2 alone, inside `mcp_client.py`, because it helps with the present tools. Then 3 to 5 together as the new module.
An update of the pin to 0.0.87 or newer is not needed for the design. It would give the server's own diff as a small interim step. I found the diff
in the npm bundles of 2026-12-10 and 12-17, and not in those of 11-09 (our pin) and 11-18.

## 6. Open questions

- **The main test is missing.** Run 20 to 30 fixed tasks three times on 1214: today's tools, outline only, the four tools. Count success, rounds,
  tokens and cost. Without this the choice between `browser_act` and code only (browser-use 1.0) stays open. Report 15 has numbers for code.
- Why both `act` and `script`: small models did better with ids in one report (3.1), and programs saved most tokens in another (4.8). GUESS.
- My prototype loses table structure: each cell becomes text. Price tables may need `row` lines. It also repeats some field labels as text.
- 12,000 characters is a choice from 8 pages, not a tuned value. Hidden and off-screen text is still in the tree. A visibility filter needs page script.
- I measured with 0.0.84, because it was installed. I read 0.0.85 only as a bundle.
- Not tested: closed shadow DOM, cross-origin payment frames, canvas, long virtual lists, the relay to the user's own Chrome.
- Whether the file link of a click can be read with `read_file` in both install modes. The native mode writes to `browser-output` in the
  workspace (`EX/executor.py:5273`). The Docker mode sets no `--output-dir`. No prompt line tells the model about this.
- Skyvern's Cloudflare result is for V4 Flash. Check whether a host in our route ignores the token caps for 1214.
