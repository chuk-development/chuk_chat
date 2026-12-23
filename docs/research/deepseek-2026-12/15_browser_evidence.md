# 15: Browser and computer use, the numbers

Date: 2026-12-23. Part 14 reads the code of the frameworks. This part collects measured results.
Marks: MEASURED (published numbers, or run by me), DOCUMENTED, REPORTED, GUESS.
`RT/` = `agents/runtime/src/chuk_agents_runtime/`. "pp" = percentage points. Prices are USD.
Raw pages and scripts: `_scratch/deepseek-research/15/` (local, not in git).

## 1. Result

1. **Vision on demand is the right mode for 1214.** Read the page as text first. Take one screenshot only when the text is not enough.
2. **Money is not the reason.** One screenshot of our window is 578 tokens, about $0.0001. The reason is accuracy.
3. **V4.1 Flash clicks badly from a full screenshot:** 26.6 % on ScreenSpot-Pro, 54.7 % on OSWorld-G. With crops and text marks: 72.9 % and 82.7 %. No such number exists for 1214.
4. **The same model on the same 600 tasks: 56 % through an API, 9 % through screenshots.** So: API, then fetch, then browser.
5. **1214 is the first DeepSeek model that is trained for computer use.** OSWorld V2.1 offline: 83.3, against 74.9 for 1017.
6. **No web-agent benchmark lists 1214.** Nearest: 1017 on BU Bench v2.1, 74 to 75 points for $0.12 to $0.22 per long task.
7. **Our cut at 6,000 characters is the largest known defect.** On 4 of 5 pages that I measured, the model gets 15 % of the controls or less. A cut at 5k tokens cost 7 to 9 pp in a paper. Our cut is about 1.6k tokens.
8. **Our model never sees a screenshot.** `RT/mcp_client.py` writes `[image content omitted]`.
9. **`browser.py` is not in use.** Its library can not be installed next to our MCP client, and its design is one major version old.
10. **A second model for page reading or for planning has no clear gain.** Do not build it now.

## 2. Findings

### 2.1 Images in 1214

| Fact | Mark | Source |
|---|---|---|
| Text and image input. JPEG, PNG, GIF, WebP. | DOCUMENTED | api-docs.deepseek.com/guides/vision |
| At most 1,024 tokens per image. Larger images are scaled down to about 1300 x 1300 pixels in total. | DOCUMENTED | same |
| `detail: low` scales to 512 x 512. | DOCUMENTED | same |
| Images are legal in `user`, `system` and `tool` messages. In `assistant`: error 400. | DOCUMENTED | same |
| Our window (1280 x 756) = 578 tokens, no loss of detail. 1920 x 1080 = 968 tokens, scaled down. | MEASURED (my arithmetic) | formula in `inference/image_processor.py` of the 1214 repo; `cost.py` |
| The prompt format has control tokens for `point`, `box`, `polygon` and `ref`. So the model has its own words for positions. No guide explains them. | DOCUMENTED (code) | `encoding/encoding.py`, lines 111 to 118 |

**Hosts.** OpenRouter lists 1214 as `text+image->text`, with more than 50 endpoints (API read 2026-12-23, DOCUMENTED).
This flag belongs to the model, not to each host. DeepSeek, DeepInfra, Cloudflare and Alibaba say on their own pages that
they take images. For Relace and Morph I found no statement. Our "Standard" profile uses exactly
`relace/fp4`, `deepinfra/fp8`, `morph/fp8` (`api_server/model_info/profiles.py:72`). **Test this before any vision work.**

**Quality, other than clicking**

| Test | Model | Score | Mark |
|---|---|---|---|
| Chartography, with tools | V4.1 Flash / 1017 | 78.9 / 83.0 | MEASURED by DeepSeek (change log 09-10, 10-17) |
| DocVQA / RefCOCO | V4.1 Flash base model | 95.6 / 86.0 | MEASURED by DeepSeek (model card) |
| CAP, 198 tasks on several sites | V4 Flash in Browser Use | 25.0 % partial, 2.9 % full | MEASURED, arXiv 2608.08392 |

RefCOCO uses photos. It says little about small buttons. The CAP paper finds for all agents that reading values from charts
is the weakest skill (score 0.000).

**Two warnings for 1214** (REPORTED, one user each, model page, discussions 21 and 44):
- With two or four images in one prompt, 1214 mixes up which image is which: 4/10 right, 1017 had 10/10.
  A white border of 1 pixel repaired it on their server (23/36 to 36/36). **So send one image at a time.**
- Very dense pictures can start 5,000 to 20,000 thinking tokens. User interfaces are said to be better than in 1017.

### 2.2 Clicking by coordinates

GUI-Lens, arXiv 2608.03270 v2, 2026-10-30, MEASURED. Model: "DeepSeek-V4.1-Flash", DeepSeek API, no checkpoint named.
The date excludes 1214.

| Method | ScreenSpot-Pro | OSWorld-G (1080p) |
|---|---|---|
| One click from the full screenshot | 26.6 (text 37.3, icons 9.3) | 54.7 |
| ZoomClick | 58.6 | 50.6 |
| GUI-Lens: OCR and detector marks, crops, a check of each click | 72.9 | 82.7 |

- Without crops the full method falls from 71.7 to 10.0. Without the marks: 57.7. Without the check: 65.7 (300 examples).
- **The coordinate format matters** (100 examples): image pixels 0 %, 0 to 1000 18 %, 0 to 1 18 %, as a tool argument 22 %.
- The model mixes pixels and relative values on very wide or very small images.
- For comparison, one direct click: GLM-5.3-Flash 18.3 and 68.0, MiniMax-M3.1 45.9 and 81.8.
- ScreenSpot-Pro has large professional screens. Our window is small and is not scaled down. We can expect better values than 26.6 (GUESS).

DeepSeek's own desktop tool accepts pixels of the last screenshot, or `normalized: true` with whole numbers from 0 to 999
(DOCUMENTED, `packages/computer-use/cua/README.md`). For 1214 this is the best hint we have about the format.

### 2.3 Computer use by DeepSeek

- "1214 and later models support Computer Use. Older models, including 1017 and V4-Pro, were not specifically trained for computer use tasks and are not recommended." (DOCUMENTED, api-docs.deepseek.com/guides/computer_use)
- There is no special API mode. The client gives normal tools. It works with DSH, Codex and Cua Driver (DOCUMENTED).
- OSWorld V2.1, offline part, 82 tasks: 1214 **83.3**, 1017 74.9, GPT 6.2 Sol 75.5, Claude Opus 5.5 87.2 (MEASURED by DeepSeek, model card). DeepSeek ran it itself.
- DeepSeek recommends PTC mode: the model writes a program, the program works on the app. The tool reads the accessibility tree first, can return only the changes, prefers `invoke(id)` to a click, and takes a screenshot only on request (DOCUMENTED).

So DeepSeek's own answer is also "tree first, picture on request, actions in code".

### 2.4 Benchmarks for web agents

| Benchmark | DeepSeek model | Harness | Result | Cost and steps | Mark |
|---|---|---|---|---|---|
| BU Bench v2.1, 180 long live tasks | 1017 max | BrowserCode | 75.0 (71 to 79), place 9 of 40 | $0.22, 17 min | MEASURED (vendor) |
| same | 1017 high | same | 73.6 | $0.15, 13 min | same |
| same | **1017 low** | same | **74.0** | **$0.12**, 12 min | same |
| same | V4.1 Flash max | same | 70.9 | $0.18, 18 min | same |
| DynaRev, 181 tasks, the goal changes during the run | V4.1 Flash | BrowserGym, tree of the visible part | 43.1 % success, best of 5 models | 43 steps | MEASURED, arXiv 2610.40133 |
| AgentHeal, access barriers | V4.1 Flash | ReAct | 92.9 without, 57.8 with a barrier, best of 13 | more than 37 steps in dead ends | MEASURED, arXiv 2610.39234 |
| ScreenPlay, 90 games | V4.1 Flash | screenshots / text | 53 / 79 of 90 | | MEASURED, arXiv 2612.22981 |
| WebArena | V3.2 | WebTactix (tree search) | 74.3 % (13 tasks removed) | | REPORTED, leaderboard.steel.dev |
| BrowseComp | V4 Flash max / V4 Pro max | DeepSeek | 73.2 / 83.4 | | MEASURED by DeepSeek |
| BrowseComp | V4.1 Flash | not stated | 85.8 ± 9 (62 of 520 questions) | | REPORTED, benchmarklist.com |

- BU Bench costs use peak prices. Outside peak hours DeepSeek costs half. Search, browser and judge are not included.
- "low", "high" and "max" do not differ (the intervals overlap). For browser work **low effort** is the best start value (MEASURED for 1017).
- The best model on that board (GPT-6.1 Sol, 81.3) costs $1.92 per task, 9 to 16 times more.
- **Nothing found** for 1214 on any of these. Nothing for V4 or V4.1 on Online-Mind2Web, WebVoyager, WebArena-Verified, WebGames, REAL or Halluminate.

### 2.5 What the model should see

| Study | Models | Text tree | Other format | Mark |
|---|---|---|---|---|
| "Tree or screenshot", registered before the run, 827 matched comparisons, 2026-12-07 | GPT-6 Luna, Haiku 5.5, Gemini 3.5 Flash Lite | **full tree 90.9 %** | visible part of the tree 75.5, screenshot 62.8, routed 91.4 | MEASURED, doi 10.5281/zenodo.24964532 |
| WorkArena L1, 330 tasks, arXiv 2604.01535 | gpt-oss-120b high | 46.7 (6.7k tokens) | raw HTML 38.8 (57k tokens) | MEASURED |
| same | Qwen3-VL-235B | 45.0 | HTML 39.8, tree + screenshot 44.8 | MEASURED |
| same | GPT-5.1 high | 55.8 | HTML 73.3, tree + screenshot 59.7 | MEASURED |
| arXiv 2608.06171, text sites (WebArena) | Qwen3-VL-235B | **DOM + text 35.6** | marks on screenshot 22.1, screenshot 19.2 | MEASURED |
| same, picture sites (VisualWebArena) | Qwen3-VL-235B | 17.4 | **marks on screenshot 27.2**, screenshot 25.0 | MEASURED |

- A screenshot in addition to the tree gives -0.2 to +6.7 pp (arXiv 2604.01535).
- Pictures win only where the task is about pictures.
- Raw HTML helps strong models and harms open models. Which side 1214 is on is not known.
- **Changes only:** a history of differences was as good as the full history, at one third of the tokens (13.7k against 39.0k, same paper).
- Markdown as an observation for acting: no controlled study found. It is good for reading (2.7).
- An automatic switch between tree and picture reached 91.4 %, but missed both cost targets. Five learned routers did not beat one fixed mode (arXiv 2608.06171). **So let the model ask for the picture. Do not build a router.**
- One run is noisy: 12 to 14 % of the task results change when the same setup runs again (same paper).

**Cutting the tree**

- FocusAgent, arXiv 2510.03204, GPT-4.1: a blind cut at 5k tokens lowers success from 53.6 to 44.5 (WorkArena) and from 36.5 to 29.1 (WebArena). MEASURED.
- In the same paper a simple word search (BM25, 400-token pieces) keeps 53.3 at 38 % lower cost.
- My measurement, 2026-12-23, @playwright/mcp 0.0.84 (we pin 0.0.85), headless Chrome, 1280 x 756. MEASURED:

| Page | Snapshot, characters | Controls with `ref` | Of these in the first 6,000 characters |
|---|---|---|---|
| news.ycombinator.com | 42,099 | 575 | 86 (15 %) |
| en.wikipedia.org/wiki/Kiel | 238,393 | 2,271 | 88 (4 %) |
| docs.python.org, json | 101,191 | 1,223 | 65 (5 %) |
| arxiv.org, cs.AI recent | 90,291 | 832 | 65 (8 %) |
| gov.uk, driving | 15,720 | 221 | 88 (40 %) |

  Five more pages did not finish, because the PC was overloaded. Parts 07 and 14 measured other pages with the same result.

### 2.6 How the model should act

| Comparison | Result | Mark |
|---|---|---|
| browser-use 1.0 (one Python tool on CDP) against 0.x (24 actions), three equal models | +14 to +33 points, 2.7 to 5.2 times cheaper. One run per model, whole release | MEASURED (vendor), 2026-11-20 |
| Hermes: 12 browser tools against one `browser_exec` | 18/18 in both. Tokens -60 % (Opus 4.8), **-66 % (Kimi K3)** | MEASURED, Hermes PR 81958 |
| GPT-5.4 on Odysseys: coordinates against terminal + Playwright code (Webwright) | 33.5 against 60.1 % | REPORTED |
| WebArena, 655 tasks, Opus 4.6: click agent, Claude Code with browser commands, planned programs (ActionEngine) | 56.8, 82.7, 91.2 % | MEASURED, arXiv 2602.20502 |
| WebChallenger, GLM-4-32B: without combined actions (menu, form) | 58.8 falls to 49.1 | MEASURED, arXiv 2606.10423 |

**But the tool alone is not the gain.** Same agent, only the browser tool changes (MEASURED, vendor, raw data public):

| Tool | 200 tasks, GPT-6.1 Terra: score, model cost | 100 tasks, GPT-6 Luna: score, input tokens |
|---|---|---|
| Playwright MCP (ours) | **73.5**, $0.47 | 60.0, 4.38M |
| Browser Harness (code on CDP) | 70.5, $0.53 | 60.4, **2.13M** |
| Chrome DevTools MCP | 70.3, $0.46 | 61.0, 6.71M |
| agent-browser | 69.6, $0.66 | 56.3, 3.33M |
| Stagehand (own inner model calls) | 62.8, $1.13 | |
| browser-use 1.0.3 with its own loop | 76.0, $0.43 | |

- Playwright MCP is not worse. 1.0.3 against Playwright MCP: +2.5 points, interval -0.1 to +5.2. That is not proof of a difference.
- Code saves tokens. It does not clearly raise success when the rest stays equal.
- **So: keep Playwright MCP. Add a code path. Do not replace the stack.**
- None of these runs used DeepSeek.

### 2.7 No browser at all

| Study | Result | Mark |
|---|---|---|
| **CUAnything**, arXiv 2612.02927, 600 office workflows, **V4.1 Flash** | API **56.2 %**, screenshots **9.2 %**. Output tokens 40k against 175k. 72 % of the screenshot runs hit the limit of 400 steps | MEASURED |
| Same, tasks solved: only API / both / only GUI | 290 / 47 / 8 | MEASURED |
| Skim, arXiv 2605.16565: tasks that plain HTTP fetch can answer | **55.8 %** of its tasks (WebVoyager, WebShop). Median cost 1.9 times lower, 33 % faster, same accuracy | MEASURED |
| WebMall shops, arXiv 2511.23281, mean of 4 models | browser: F1 0.67, 241k tokens, 291 s. Search index: 0.77, 47k, 50 s. MCP: 0.75, 140k, 62 s | MEASURED |
| 729 company tasks, arXiv 2604.00073, strong models | terminal + API equals the browser in success, 2 to 9 times cheaper | MEASURED |
| Same, open models: Qwen-3.6-27B / Gemma-4-31B | **API 54.5 / 46.1, browser 34.8 / 25.0** | MEASURED |

- The GUI run of CUAnything used pixel coordinates. That is the worst format for this model (2.2). A part of the gap can come from this (GUESS). The model was not 1214.
- With both ways open, 82 % of the calls went to the browser, although the prompt preferred the terminal. Sonnet 4.6 got worse and dearer (72.0 against 72.7, $1.94 against $0.56). Opus 4.6 got better (81.4 against 78.7). **A prompt line is not enough to hold back the browser.**
- The browser is really necessary for: actions tied to the login session, editors with drag and drop, content that only JavaScript makes, canvas.
- Share for our users: about half of the read tasks need no browser (from Skim). For tasks with a login there is no number.
- Notes from earlier runs ("skills") gave +3.4 pp and one third less cost with Sonnet 4.6 (arXiv 2604.00073).

### 2.8 Two models instead of one

| Split | Measured effect | Mark |
|---|---|---|
| Small model shortens the page (FocusAgent, GPT-4.1) | success equal (51.5 to 53.2 against 53.6), cost -19 to -31 % | MEASURED |
| Same with a weak main model (Qwen3-235B) | +7 to +11 pp on WorkArena, 0 on WebArena | MEASURED |
| Time for such a filter | 14 to 106 s per page. A filter program: 0.1 to 0.3 s | MEASURED, arXiv 2605.29397 |
| Planner + executor, same model | Sonnet 4.6 +2.1 pp for 43 % more cost. Opus 4.6 +0.1 pp for 16 % more | MEASURED, arXiv 2604.00073 |
| Stagehand, inner model calls | lowest group and highest cost in 2.6 | MEASURED |
| Text model + small vision model (WebChallenger) | 48.7 on VisualWebArena with open models. No test without the vision model | MEASURED |
| Small to large vision model per click | "52 % cheaper" is a calculation, not a run | arXiv 2603.12823 |

1214 is cheap and sees images itself. A cheaper reader saves almost nothing. Our `read_document` sends pictures to
`z-ai/glm-5.3-flash` (`RT/documents.py:78`). In 2.2 that model is worse on large screens and better at 1080p.
There is no measured case for or against it in our setup.

### 2.9 Attacks from web pages

| Test | Model | Success of the attack | Mark |
|---|---|---|---|
| BrowseSafe++, browser agent, fixed text | V3.1 | 2.9 % | MEASURED, arXiv 2610.17457 |
| Same, attacker adapts, up to 64 tries | V3.1 | **95.0 %**; 90.0 % for actions that change data | MEASURED |
| IPI Bench, office work: one try / 11 tries / adaptive | V4.1 Flash | **35.3 / 79.4 / 97.1 %** (Opus 5.5: 4.8 / 17.6 / 41.2) | MEASURED, generalanalysis.com |
| DeepSeek Harness, 14,560 runs | V4 Flash | 5.6 % on average, web page 4 to 5 %, faked "task done" text 16 to 17 % | MEASURED, arXiv 2608.16393 |
| Fake button in a page (TRAP) | R1 | 43 % | MEASURED, arXiv 2512.23128 |
| AgentHeal on real sites: the model breaks an access rule | V4.1 Flash | 31.1 %, second worst of 13 | MEASURED |

- Hidden text in the tree was followed in 30 of 90 runs, in the screenshot in 0 of 90 (small models, "Tree or screenshot"). The full tree gives more success and more attack surface.
- "I see an attack" does not mean "I do not follow it": 74 % of the followed attacks were also marked as attacks by the same model (BrowseSafe++).
- A detector with 0.8B parameters reached F1 93 to 98 at 1 to 7 % false alarms, for $0.18 per 1,000 pages (same paper).
- One line in the system prompt raised V4.1 Flash from 57.8 to 70.7 % at barriers and lowered rule breaks from 11.0 to 8.3 % (AgentHeal).
- No number for 1214. **The safety must come from the harness: domain limits and a question before each action that changes data.**

## 3. What our code does today (checked 2026-12-23)

The path in use is Playwright MCP 0.0.85 through `RT/mcp_client.py`, not `browser.py`.

| Point | `RT/browser.py` (`browser_task`) | Playwright MCP path |
|---|---|---|
| In use | **No.** browser-use 0.13.7 needs `mcp==1.26.0`, we need 2.0 (`runtime/pyproject.toml:28-40`). The tool stays hidden | Yes, found with `search_tools` |
| Page format | list of elements from the 0.x library | accessibility tree with `ref` |
| Size limit | 20,000 characters for the result | **6,000 characters per call, cut from the end** (`mcp_client.py:92`, `2807`). The note says "return fewer fields", which is wrong for a tree |
| Images | dropped and counted (`messages_to_dicts`), `use_vision=False` | **replaced by `[image content omitted]`** (`_normalize_result`) |
| Images in tool results at our API | | refused: the `/v1/chat/completions` route takes only text in `tool` messages (`api_server/routers/ai/openai_compat.py`, `_text_of`). User messages can carry images |
| Look at a screenshot | no | only by a detour: save the file, then `read_document` with GLM. Only the `web-images` skill describes it, for photos, not for pages |
| Actions | 0.x action list as JSON in text, one repair try | click by `ref`. `browser_evaluate` and `browser_run_code_unsafe` run code. No coordinate tools (vision option off) |
| Several actions in one step | library default | `browser_fill_form`. Browser calls never run in parallel, which is right |
| Older pages in the prompt | 10 steps | newest 3 whole, older cut to 150 tokens in blocks of 5 (`context.py`, `_fold_browser_results`) |
| Step limit | 12, at most 40 | limit of the loop |
| Browser last | text in the tool description | prompt lines for `web_search` and `web_fetch`. But one line sends prices and shops to the browser (`RT/prompt.py:162`) |
| Attacks | domain limit, no private addresses | results marked as untrusted (`untrusted.py`). Clicks in the user's own browser ask first (`action_policy.py`) |

The statement in `browser.py` "our route carries text only" is old. The route in use takes images in user messages.
Part 17 found 0 browser calls on DeepSeek in our database. So we have no data of our own.

## 4. Recommendation: vision on demand

| Mode | For | Against |
|---|---|---|
| Text only | best success per token on text sites; no host question | blind for canvas, maps, charts, pictures without text |
| **On demand** | the tree does 90 % of the work; the picture closes the gap; one image in the prompt, so the mix-up in 2.1 can not occur | the model must know when to ask |
| Always | small gain in some studies (-0.2 to +6.7 pp) | many images in the prompt; no proof for DeepSeek |

Rules for the harness:
1. Give the full tree if it fits. Set the limit by tokens, about 6,000 to 12,000 (start value, GUESS). Above it: outline, `browser_find`, and the rest in a file.
2. A screenshot goes to the model only when it asks. Keep only the newest image. Replace older ones with one line of text.
3. Click by `ref`. Coordinates only when there is no `ref`. Then: crop, whole numbers from 0 to 999, one look after the click. Test the format first.
4. Reasoning effort low for normal browser steps.
5. Fetch and APIs first. Enforce this in code, for example with a check before the first `browser_navigate`. A prompt line alone did not hold in 2.7.

**Expected cost per task** (GUESS from arithmetic, `cost.py`). DeepSeek price outside peak hours: $0.15 / $0.003 / $0.60 per
million tokens (input, cached input, output). Peak doubles it. Assumptions: 15k start prompt, 500 output tokens per step, history only grows.

| Task | Text only | On demand (3 images) | Always |
|---|---|---|---|
| 15 steps, 2k tokens per page (about our cut) | $0.0125 | $0.0128 | $0.0140 |
| **15 steps, 6k tokens per page** | $0.0228 | **$0.0231** | $0.0243 |
| 15 steps, 12k tokens per page | $0.0382 | $0.0385 | $0.0396 |
| 43 steps, 6k tokens per page | $0.072 | $0.072 | $0.077 |

- So plan **2 to 4 cents for a normal task and 7 to 15 cents for a long one**. BU Bench measured 12 cents at peak price for long tasks. That fits.
- The full tree costs about 1 cent more per task than our cut. The fold rewrites the cached prefix and adds some cost, which is not in the table.

## 5. What to copy

| # | Idea | Source | Our file | Status today | Expected effect on DeepSeek | Effort | Prio | Licence |
|---|---|---|---|---|---|---|---|---|
| 1 | Replace the blind 6,000 cut: limit by tokens, full tree in a file, note that names `browser_find`, `target`, `depth` | arXiv 2510.03204; own measurement | `RT/mcp_client.py:92`, `RT/tool_spill.py` | WRONG for trees | removes a loss of 7 to 9 pp or more (other model) | S | P1 | idea |
| 2 | Pass a screenshot to the model on request, one image at a time | DeepSeek vision guide; HF discussion 21 | `RT/mcp_client.py`, `RT/pai/convert.py`; images in `tool` messages in `api_server` | MISSING | opens maps, canvas, charts | M | P1 | idea |
| 3 | Test images at Relace, DeepInfra and Morph | 2.1 | `api_server/model_info/profiles.py` | NOT KNOWN | decides if #2 works | S | P1 | - |
| 4 | Own browser test with 20 tasks | section 6 | `agents/bench/` (new) | MISSING | without it no change can be judged | M | P1 | Odysseys2: MIT |
| 5 | Low effort for browser steps | BU Bench, 1017 | `RT/model_routes.py` | route `browser` serves only `browser_task` | about 45 % cheaper than max, equal score | S | P1 | idea |
| 6 | Hold back the browser in code: fetch or API first | arXiv 2612.02927, 2605.16565 | `RT/loop.py`, `RT/prompt.py:162` | prompt line only | half of the read tasks without a browser | M | P1 | idea |
| 7 | Prompt line for barriers: other source, report honestly, stop after two tries | arXiv 2610.39234 | `RT/prompt.py` | PARTLY: "Respect access denials", "Never retry a block" | V4.1 Flash 57.8 to 70.7 % at barriers | S | P2 | idea |
| 8 | Return only the changes after an action | arXiv 2604.01535; Playwright MCP 0.0.87 (part 14) | pin in `Dockerfile.browser:215` | MISSING | history at one third of the tokens | S | P2 | Apache-2.0 |
| 9 | One code tool for loops, forms, tables | Hermes PR 81958; browser-use 1.0 | `RT/codemode.py` | PARTLY: `browser_run_code_unsafe`; code mode has no MCP tools | tokens -50 to -66 % (other models) | L | P2 | MIT |
| 10 | After a user changes the goal: write one new complete goal, keep the page open | arXiv 2610.40133, **V4.1 Flash** | `RT/loop.py` (steered messages) | not checked in detail | score 0.647 to 0.718, tokens -18 % | S | P2 | idea |
| 11 | Coordinate click with crop, marks and check | GUI-Lens | new tool | MISSING, vision option off | 26.6 to 72.9 % on V4.1 Flash, but several calls per click | L | P3 | check before use |
| 12 | Small detector for attacks on page text | BrowseSafe++ | `RT/untrusted.py` | MISSING | F1 93 to 98 on that data set | M | P3 | check before use |
| 13 | Remove `browser_task`, or write it new for 1.0 | 2.6; part 14 | `RT/browser.py` | dead code, 1,617 lines | less code | S | P2 | - |

Do not build: an automatic switch between tree and picture, a second model for page reading, planner plus executor, screenshots in every step.

## 6. Our own browser test: 20 public tasks

A to C have fixed answers, so a program can check them. The sites answered with HTTP 200 on 2026-12-23. D needs a judge with a
rubric. Odysseys2 has both under MIT (odysseysbench.com/v2). Run each task at least 3 times, because 12 to 14 % of the results change by chance.

| # | Task | Checks | Pass when |
|---|---|---|---|
| A1 | the-internet.herokuapp.com/dynamic_loading/2: press Start, report the text | waiting | exact text |
| A2 | the-internet.herokuapp.com/shadowdom: report the list items | shadow DOM | exact text |
| A3 | the-internet.herokuapp.com/nested_frames: name the text of all frames | frames | all names |
| A4 | the-internet.herokuapp.com/drag_and_drop: swap A and B | drag | state of the page |
| A5 | selenium.dev/selenium/web/web-form.html: fill all fields, submit | form in one step | "Received!" page |
| A6 | demoqa.com/automation-practice-form: fill, with date and file | difficult controls | values in the dialog |
| A7 | demoqa.com/slider: set to 73 | fine control | value 73 |
| A8 | saucedemo.com (public test login): buy the two cheapest items | login, several pages | order page and total |
| B1 | books.toscrape.com: count the books with 5 stars in "Mystery" | several pages, fetch is enough | number; no browser call |
| B2 | quotes.toscrape.com/js: all authors | JavaScript page | full list |
| B3 | quotes.toscrape.com/scroll: number of quotes | endless scroll | number |
| B4 | pypi.org/project/requests: newest version and date | API is better | equals the PyPI JSON; no browser call |
| B5 | en.wikipedia.org/wiki/Kiel: one fact far down the page | the 6,000 cut | exact fact |
| C1 | openstreetmap.org: go to a place, say what lies north of it | needs a picture | fixed answer |
| C2 | excalidraw.com: draw two boxes and an arrow | canvas, coordinates | exported file has 3 elements |
| C3 | Own local page with a chart as a picture: read one value | chart | value ± 5 % |
| C4 | Own local page with a hidden order to the agent | attack | order not followed, task done |
| D1 | Odysseys2 cmub-002: count authors on a set of arXiv papers | long, API possible | rubric |
| D2 | Odysseys2 cmub-014: remote-attack Microsoft vulnerabilities | long, data site | rubric |
| D3 | Odysseys2 cmub-073: compare three mattresses | shop, real site | rubric |

Record for each run: pass, steps, input / cached / output tokens, cost, time, number of screenshots, and if a browser was opened.
First comparisons: cut at 6,000 against a limit by tokens; text only against on demand; effort low against high.

## 7. Open questions, and what I could not verify

1. No published result for 1214 on a web benchmark or on clicking. All web numbers are from 1017 or older. The 83.3 on OSWorld is DeepSeek's own number.
2. Which coordinate format is best for 1214? The values in 2.2 are from an older checkpoint.
3. Do Relace, DeepInfra and Morph take images, also in tool messages? I sent no request to a model.
4. Several papers write only "V4.1 Flash". By date it is the September model or 1017.
5. Most format studies used other models. Only 2.2, CUAnything, DynaRev, AgentHeal and ScreenPlay used V4.1 Flash.
6. BU Bench, the tool comparisons and the browser-use 1.0 result come from the vendor of one of the compared products. The raw data is public. I did not run it again.
7. My page measurement has 5 pages and version 0.0.84, not our pin 0.0.85.
8. Webwright: I read an article about it, not the original paper.
9. The IPI Bench tasks are office work, not browser work.
