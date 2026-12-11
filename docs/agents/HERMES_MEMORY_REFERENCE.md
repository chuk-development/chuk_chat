# Hermes Agent: persona, context files, memory and learning (reference)

This document records how Hermes Agent stores its persona, loads context
files, keeps memory, and learns. It is a read-only study for CHAT-279. Every
claim has a citation into the source tree.

- Source: https://github.com/NousResearch/hermes-agent
- Commit: `01f982f2309b3e08c5d5032d715516e9083bb105`
- Local clone: `_scratch/chat279/hermes-agent` (paths below are relative to it)
- Licence: MIT License, "Copyright (c) 2025 Nous Research" (`LICENSE:1-3`).
  `LICENSE` also has a "Third-Party Credentials and Fork Notice": forks and
  redistributions must use their own Google Cloud OAuth client. They must not
  reuse the Nous Research Google OAuth client ID. The MIT grant does not cover
  those registered client credentials (`LICENSE:25-32`).

Citation format: `file:line`. When the docs (`apps/docs/content/en/...`) and
the code disagree, this document says so and follows the code.

Short prompt quotes below are verbatim. They are MIT-licensed text.

---

## 1. File layout

### 1.1 SOUL.md (persona)

- Location: `$HERMES_HOME/SOUL.md`. The default home is `~/.hermes`
  (`agent/prompt_builder.py:1547`, `hermes_constants.py:249-250`). Hermes does
  not look for SOUL.md in the working directory
  (`apps/docs/content/en/user-guide/features/context-files.md:111-112`).
- Seeding: on first run, `_ensure_default_soul_md()` writes
  `DEFAULT_SOUL_MD` if the file does not exist. It also upgrades a legacy
  comment-only scaffold. It never touches a file the user changed
  (`hermes_cli/config.py:511-523`). New profiles get the same seed
  (`hermes_cli/profiles_initialization.py:114-115`).
- Default content: one paragraph of 663 characters
  (`hermes_cli/default_soul.py:9-17`; the repo-root `SOUL.md` is the same
  text). It starts: "You are Hermes Agent, built by Nous Research. Be
  direct: match the length of your reply to the weight of the ask". It is a
  behaviour spec, not a trait list (`agent/prompt_builder.py:164-165`).
- Fallback: when no SOUL.md loads, the prompt uses `DEFAULT_AGENT_IDENTITY`,
  which is the same text (`agent/prompt_builder.py:163-172`,
  `agent/system_prompt.py:576-582`).
- Loading: `load_soul_md()` reads the file with a 5 s timeout
  (`agent/prompt_builder.py:43`, `:1526-1574`). It scans the text with the
  "context" threat scope. For the user's own SOUL.md a hit only logs a
  warning; the file still loads. A SOUL.md that a profile distribution owns
  is blocked on a hit (`agent/prompt_builder.py:87-113`, `:1559-1571`).
- Truncation: SOUL.md uses the same cap as project context files (see 1.2)
  (`agent/prompt_builder.py:1571-1572`).
- Slot: SOUL.md is identity slot #1 at the top of the stable tier
  (`agent/system_prompt.py:786`). When it loads there, the context-file
  builder skips it so it is not injected twice
  (`agent/prompt_builder.py:1800-1801`).

Disagreement: the legacy scaffold text says "This file is loaded fresh each
message -- no restart needed." (`hermes_cli/default_soul.py:24`). The code
caches the prompt per session. SOUL.md edits do not reach a continuing
session before `/new`, a compaction, or an operator refresh
(`agent/prompt_refresh.py:3-4`, `agent/system_prompt.py:840-843`).

### 1.2 Project context files (.hermes.md, AGENTS.md, CLAUDE.md, .cursorrules)

Only ONE project context type loads per session. The first type with a
non-empty file wins (`agent/prompt_builder.py:1680-1688`, `:1779-1781`,
`:1798-1799`):

1. `.hermes.md` or `HERMES.md`. Nearest match, walking from the cwd up to the
   git root. Without a git root, the cwd only. YAML frontmatter is stripped
   (`agent/prompt_builder.py:144-160`, `:1721-1726`).
2. AGENTS chain. Directories from the git root down to the cwd. In each
   directory the first non-empty of `AGENTS.override.md`, `AGENTS.md`,
   `agents.md` wins. Each file becomes its own section. Identical copies are
   deduplicated. The merged chain gets one more cap
   (`agent/prompt_builder.py:1626-1652`, `:1729-1750`).
3. `CLAUDE.md` or `claude.md`. Cwd only (`agent/prompt_builder.py:1655-1667`).
4. `.cursorrules` plus `.cursor/rules/*.mdc`. Cwd only. All non-empty files
   are concatenated (`agent/prompt_builder.py:1670-1677`, `:1761-1770`).

Rules that apply to every context file:

- Threat scan with the "context" scope. A hit replaces the file with
  `[BLOCKED: <file> contained potential prompt injection (...). Content not
  loaded.]` (`agent/prompt_builder.py:104-113`).
- Each file renders as `## <label>` under the header `# Project Context`
  with the line "The following project context files have been loaded and
  should be followed:" (`agent/prompt_builder.py:1600-1603`, `:1805-1806`).
- Truncation cap: config key `context_file_max_chars` when set. Otherwise
  6 % of the model window in chars (4 chars per token), with a floor of
  20,000 and a ceiling of 500,000 chars (`agent/prompt_builder.py:1043-1064`,
  `agent/model_metadata.py:2280`).
- Truncation shape: keep 70 % head and 20 % tail. Insert a marker that names
  the omitted headings and tells the agent to `read_file` the full file
  (`agent/prompt_builder.py:1044-1045`, `:1476-1507`). The warning also goes
  to the chat status line (`agent/system_prompt.py:846-848`).
- Read timeout: 5 s, config key `context_file_read_timeout`
  (`agent/prompt_builder.py:38-51`).
- A cwd that fell back to the Hermes install tree loads no project context
  (`agent/prompt_builder.py:1711-1718`).

Subdirectory hints: when a tool call touches a subdirectory, Hermes loads
that directory's `AGENTS.override.md`, `AGENTS.md`, `agents.md`, `CLAUDE.md`,
`claude.md` or `.cursorrules` and appends it to the TOOL RESULT. The system
prompt does not change. The cap is 32,000 chars per file. The walk goes up to
5 ancestor levels (`agent/subdirectory_hints.py:1-5`, `:20-29`).

### 1.3 MEMORY.md and USER.md

- Path: `$HERMES_HOME/memories/MEMORY.md` and `.../USER.md`
  (`tools/memory_tool.py:38-40`, `tools/memory_tool_store.py:306-308`).
  A profile has its own home, for example
  `~/.hermes/profiles/work/memories/`
  (`apps/docs/content/en/user-guide/features/memory.md:82`).
- Roles: MEMORY.md holds the agent's notes (environment, conventions, tool
  quirks, lessons). USER.md holds the user profile (name, role, preferences,
  style) (`tools/memory_tool.py:395-396`).
- Format: plain text entries joined by the delimiter `"\n§\n"` (newline,
  section sign, newline) (`tools/memory_tool_store.py:25`). Parsing splits on
  the full delimiter, so a bare `§` inside an entry survives
  (`tools/memory_tool_store.py:703-706`). Entries can span lines.
- Limits: MEMORY.md 2,200 chars, USER.md 1,375 chars
  (`hermes_cli/config_defaults.py:1267-1268`,
  `tools/memory_tool_store.py:187`). The count is the length of the joined
  file, delimiters included (`tools/memory_tool_store.py:316-317`).
- Why chars, not tokens: "budgets are in chars (model-independent)"
  (`tools/memory_tool_store.py:2`). One cap works for every tokenizer. The
  config comments give the token estimate at 2.75 chars per token: about 800
  and 500 tokens (`hermes_cli/config_defaults.py:1267-1268`).
- Reading: UTF-8 with BOM strip; strict decode. An unreadable existing file
  blocks every write, so a save never wipes it
  (`tools/memory_tool_store.py:685-701`, `:44-49`).
- On load, duplicates are removed (first wins)
  (`tools/memory_tool_store.py:247-248`). A file over its limit stays loaded
  and logs a warning. Hermes never truncates user memories
  (`tools/memory_tool_store.py:250-256`).

---

## 2. System prompt assembly

### 2.1 Order of blocks

`build_system_prompt_parts()` builds three tiers in this order: stable,
context, volatile (`agent/system_prompt.py:774-837`, `:840-849`).

Stable tier:

1. Identity: SOUL.md, or `DEFAULT_AGENT_IDENTITY` (`agent/system_prompt.py:786`).
2. Hermes help pointer (docs URL, `hermes-agent` skill)
   (`agent/system_prompt.py:790-797`).
3. Task-completion and parallel-tool guidance, then the tool guidance block.
   The tool guidance block joins: memory guidance, `SESSION_SEARCH_GUIDANCE`,
   `SKILLS_GUIDANCE`, Kanban guidance. Each part appears only when its tool is
   loaded (`agent/system_prompt.py:585-615`, `:289-313`).
4. Steer-channel note, model-gated guidance (`agent/system_prompt.py:598-614`).
5. Provider identity fix for Alibaba (`agent/system_prompt.py:618-629`).
6. Pinned skills from `skills.auto_load` (`agent/system_prompt.py:799-800`).
7. Coding brief prefix (`agent/system_prompt.py:805-806`).

Context tier:

8. Caller `system_message`, project context files, workspace snapshot,
   environment probe, bot-mode protocol, platform hint, user-device block
   (`agent/system_prompt.py:808-819`, `:734-750`).

Volatile tier:

9. Skills index (`## Skills` block) (`agent/system_prompt.py:823`).
10. MEMORY block, then USER PROFILE block, then the external memory provider
    block (`agent/system_prompt.py:548-573`, `:823`).
11. Plugin sections, active profile line, timestamp line, runtime
    environment hints (`agent/system_prompt.py:826-836`).

Rationale: the stable prefix stays byte-identical across sessions and
profiles. Runtime-mutable parts (skills, memory) come last, so a change
re-prefills only the tail (`agent/system_prompt.py:775-781`, `:820-823`).

### 2.2 Frozen snapshot vs live state

- `MemoryStore.load_from_disk()` captures `_system_prompt_snapshot` once
  (`tools/memory_tool_store.py:222-259`). `format_for_system_prompt()`
  returns only that snapshot: "Frozen load-time snapshot (NOT live state —
  mid-session writes don't touch it, preserving the prefix cache)"
  (`tools/memory_tool_store.py:657-660`).
- The tool header says the same: "Both enter the system prompt as a FROZEN
  snapshot at session start; mid-session writes hit disk but never change the
  prompt (prefix cache intact)." (`tools/memory_tool.py:2-4`).
- Writes go to disk at once (`tools/memory_tool_store.py:398-403`). Tool
  results show the live usage (`tools/memory_tool_store.py:662-675`).
- The whole prompt is cached on `agent._cached_system_prompt`. It is "only
  rebuilt after compression" (`agent/system_prompt.py:840-843`).

When a memory edit reaches the prompt:

1. Next session (`/new` or a new CLI run). The new agent calls
   `load_from_disk()` (`agent/agent_init.py:1162`).
2. After a context compaction in the SAME session.
   `invalidate_system_prompt()` reloads memory from disk, and the compactor
   ALWAYS rebuilds the prompt (`agent/system_prompt.py:852-870`,
   `agent/conversation_compression.py:2991`, `:3006-3021`).
3. After an operator runs `hermes sessions refresh-prompts`. The next turn
   rebuilds once (`agent/prompt_refresh.py:1-13`, `:88-100`).

Disagreement: the docs say changes "won't appear in the system prompt until
the next session starts" (`apps/docs/content/en/user-guide/features/memory.md:57`).
The code also refreshes at compaction (case 2 above).

Threats at load time: an entry that matches the strict threat scan is
replaced in the SNAPSHOT by a `[BLOCKED: ...]` placeholder. The live list
keeps the raw text so the user can see and remove it
(`tools/memory_tool_store.py:223-243`, `:258`).

### 2.3 Memory block header format

`_render_block()` (`tools/memory_tool_store.py:677-683`) renders:

```
══════════════════════════════════════════════
MEMORY (your personal notes) [67% — 1,474/2,200 chars]
══════════════════════════════════════════════
entry one
§
entry two
```

- Separator: 46 x `═` (`tools/memory_tool_store.py:681`).
- Titles: `MEMORY (your personal notes)` and `USER PROFILE (who the user is)`
  (`tools/memory_tool_store.py:22-23`).
- Usage: `{pct}% — {current:,}/{limit:,} chars`, percent capped at 100
  (`tools/memory_tool_store.py:325-327`).
- An empty store renders nothing (`tools/memory_tool_store.py:679-680`).

### 2.4 Prompt-cache rationale

- Hermes keeps the prompt byte-stable so provider prefix caches stay warm
  (`agent/system_prompt.py:840-843`, `agent/prompt_refresh.py:3-10`).
- The background review fork reuses the parent's exact system prompt and
  `tools[]` so its requests hit the same cache
  (`agent/background_review.py:5-6`, `:1026-1030`, `:1057-1064`).
- Subdirectory context goes into tool results, not the prompt, for the same
  reason (`agent/subdirectory_hints.py:1-5`).

---

## 3. The memory tool

### 3.1 Name and schema

- Name `memory`, toolset `memory` (`tools/memory_tool.py:471-473`).
- Advertised schema (`tools/memory_tool.py:376-441`):
  - `target`: string, enum `["memory", "user"]`. Required.
  - `operations`: array, required. Each item is
    `{action: "add"|"patch"|"remove", content?: string, old_text?: string}`,
    `additionalProperties: false`, `action` required.
- The handler still accepts the old flat shape (`action`, `content`,
  `old_text`, `new_text` alias) for old transcripts
  (`tools/memory_tool.py:401-403`, `:471-482`).
- When only one store is enabled, the enum and the description narrow to
  that store (`tools/memory_tool.py:445-468`).

### 3.2 Actions

- `add`: append one entry (`tools/memory_tool_store.py:405-421`).
- `patch`: replace ONE span inside the matched entry; the rest stays.
  The span must occur once in the entry (overlapping counts too). A no-op
  patch is an error (`tools/memory_tool_store.py:437-470`, `:131-150`).
- `remove`: delete the whole matched entry
  (`tools/memory_tool_store.py:472-476`).
- There is no `read` action. Memory arrives in the system prompt
  (`apps/docs/content/en/user-guide/features/memory.md:98`).
- `replace` is removed. A call gets the error "'replace' is not available;
  use 'patch'. ..." (`tools/memory_tool.py:168-170`, `:261-262`, `:280-281`).
  Old staged `replace` writes still replay (`tools/memory_tool.py:165-167`).

### 3.3 Batches

- One call writes one target. All operations apply atomically. The limit is
  checked only on the FINAL result, so one batch can free space and add
  (`tools/memory_tool_store.py:570-575`, `:626-637`).
- A failed op aborts the whole batch. Nothing is written
  (`tools/memory_tool_store.py:609-610`, `:368-377`).
- A batch that would empty a non-empty store is refused, unless it is a
  single `remove` (`tools/memory_tool_store.py:614-625`).
- An op with a different nested `target` is refused
  (`tools/memory_tool.py:340-350`).

### 3.4 Substring matching (patch, remove)

- `old_text` selects one entry. A whole-entry exact match wins first. Then a
  byte-exact substring. Then a typography-folded match: all quote kinds fold
  to `'`, all dash kinds to `-`, whitespace runs to one space, literal `\n`
  to a space (`tools/memory_tool_store.py:73-108`).
- Two different matching entries: error "Multiple entries matched ... Be more
  specific." with previews (`tools/memory_tool_store.py:486-490`).
- No match: error with up to 3 `closest_entries` (word overlap of 30 % or
  more) (`tools/memory_tool_store.py:111-127`, `:120`).

### 3.5 Budget overflow

- A lone `add` over the limit fails with the current entries. The message
  tells the model to consolidate in ONE batch: "Retry as ONE 'operations'
  batch that removes or shortens (patch) stale entries from current_entries
  below to free at least N chars AND adds this entry"
  (`tools/memory_tool_store.py:334-341`).
- A patch that grows past the limit fails the same way
  (`tools/memory_tool_store.py:462-467`).
- Batch aborts do NOT echo `current_entries`, so retries do not grow the
  context (`tools/memory_tool_store.py:343-352`).
- Retry cap: after 3 failed consolidation attempts in one turn, the tool
  returns a terminal result: "Stop retrying memory calls — leave memory
  unchanged for now and continue with your reply to the user."
  (`tools/memory_tool_store.py:185`, `:199-214`).
- Memory never auto-compacts. The model must make room itself
  (`apps/docs/content/en/user-guide/features/memory.md:28-36`).
- A remove-only batch passes even when the store is over a lowered cap
  (`tools/memory_tool_store.py:627-631`).

### 3.6 Deduplication

- `add` of an existing exact entry returns success "Entry already exists (no
  duplicate added)." (`tools/memory_tool_store.py:414-415`).
- In a batch a duplicate `add` is skipped, not an error
  (`tools/memory_tool_store.py:535-537`).
- Load and every write re-read deduplicate the list
  (`tools/memory_tool_store.py:248`, `:375`).

### 3.7 Security scan of entries

- Every `add` content and every patched result is scanned with the STRICT
  threat scope before a write (`tools/memory_tool_store.py:28-31`, `:410-411`,
  `:146-148`, `:591-595`).
- Pattern library: `approval/threat_patterns.py`. Scopes are cumulative:
  "all" is everywhere, "context" adds promptware and role hijack, "strict"
  adds aggressive checks for memory (`approval/threat_patterns.py:1-8`,
  `:169-170`).
- Pattern IDs (with scope), `approval/threat_patterns.py:66-165`:
  - all: `prompt_injection`, `sys_prompt_override`, `disregard_rules`,
    `forget_rules`, `bypass_restrictions`, `html_comment_injection`,
    `hidden_div`, `deception_hide`, `exfil_curl`, `exfil_wget`,
    `read_secrets`.
  - context: `role_hijack`, `role_pretend`, `leak_system_prompt`,
    `remove_filters`, `fake_update`, `identity_override`, C2 patterns
    (`c2_node_registration`, `c2_heartbeat`, `c2_task_pull`,
    `c2_network_connect`, `known_c2_framework`, `c2_explicit`), `forced_action`,
    anti-forensic patterns, `env_var_unset_agent`.
  - strict: `send_to_url`, `context_exfil`, `ssh_backdoor`
    (`authorized_keys`), `ssh_access`, `hermes_env` (`~/.hermes/.env`),
    `agent_config_mod` (modify AGENTS.md/CLAUDE.md/.cursorrules/.clinerules),
    `hermes_config_mod` (modify `.hermes/config.yaml` or `SOUL.md`),
    `hardcoded_secret`.
- Invisible Unicode code points are also reported
  (`approval/threat_patterns.py:203-207`).
- Text is NFKC-folded and scanned in 65,536-char chunks
  (`approval/threat_patterns.py:20`, `:214-232`).
- Error text: "Blocked: content matches threat pattern '<id>'. Content is
  injected into the system prompt and must not contain injection or
  exfiltration payloads." (`approval/threat_patterns.py:256-267`).

### 3.8 Locking and atomic writes

- Each write takes an exclusive `fcntl.flock` (Windows: `msvcrt.locking`) on
  a separate `<file>.lock` (mode 0600). It then re-reads the file under the
  lock, applies the change, and writes (`tools/memory_tool_store.py:260-294`,
  `:354-403`).
- The write is temp file + rename (`atomic_write_text`, prefix `.mem_`)
  (`tools/memory_tool_store.py:714-722`).
- Drift guard: if one entry is longer than the whole-file limit (free text
  added outside the tool), Hermes refuses writes that add text and saves a
  `.bak.<ts>` snapshot (`tools/memory_tool_store.py:26-41`, `:724-749`).

### 3.9 Approval gate

- `memory.write_approval` (default false). True: CLI prompts inline; other
  surfaces and the background review stage writes for `/memory pending`
  (`hermes_cli/config_defaults.py:1263-1266`, `tools/memory_tool.py:84-101`).
- A staged `patch`/`remove` pins the full target entry. Approval applies only
  if that entry is unchanged (`tools/memory_tool.py:64-81`, `:356-373`).
- An UNATTENDED background review may only `add`. Its `patch`/`remove` ops
  are always staged, even with the gate off (`tools/memory_tool.py:179-221`).

---

## 4. What to save: guidance text

### 4.1 Tool description (`tools/memory_tool.py:376-398`)

- Purpose: "Save durable facts to persistent memory that survive across
  sessions. Memory is injected into every future turn, so keep entries
  compact and high-signal."
- WHEN: "only for facts that apply to EVERY session regardless of task: who
  the user is, stable environment facts, standing conventions with no task
  home. Anything learned while doing a task (procedures, pitfalls, and the
  user's preferences and corrections for that kind of work) belongs in the
  task's skill via skill_manage".
- IF FULL: "an add is rejected with the current entries shown. Reissue as ONE
  batch that removes or shortens enough stale entries and adds the new one
  together."
- SKIP: "trivial/obvious info, easily re-discovered facts, raw data dumps,
  task progress, completed-work logs, temporary TODO state (use
  session_search for those). Reusable procedures belong in a skill, not
  memory."

### 4.2 System prompt guidance (`agent/prompt_builder.py:198-236`)

Built by `build_memory_guidance()`. Main points:

- "Skills come first: when you learn something while doing a task — a
  procedure, a pitfall, and the user's preferences and corrections for that
  kind of work — record it in the skill you used or built for the task
  (skill_manage), where it loads only when relevant."
- Memory is "the narrow exception for facts that apply to EVERY session
  regardless of task". "when it fills, replace or consolidate stale entries
  rather than skipping the save."
- Declarative, not imperative: "'User prefers concise responses' ✓ —
  'Always respond concisely' ✗ (imperative phrasing gets re-read as a
  directive in later sessions and can override the user's current request)."
- "A fact stale within a week belongs in session history; procedures and
  workflows belong in skills."
- With only USER.md enabled, the text says never to use `target='memory'`
  (`agent/prompt_builder.py:209-214`).

Other one-line blocks:

- `SESSION_SEARCH_GUIDANCE`: "When the user references something from a past
  conversation or you suspect relevant cross-session context exists, use
  session_search to recall it before asking them to repeat themselves."
  (`agent/prompt_builder.py:243-246`).
- `SKILLS_GUIDANCE`: "When you work out a non-trivial workflow, record it
  with skill_manage for future reuse." (`agent/prompt_builder.py:264`). The
  older "5+ tool calls" sentence was removed because Anthropic's server-side
  filter rejected it on subscription OAuth with a billing-shaped HTTP 400
  (`agent/prompt_builder.py:248-263`).

### 4.3 Store routing in the review prompt

`_MEMORY_ROUTING_BLOCK` (`agent/background_review.py:446-465`):

- USER.md: "who the user is — persona, preferences, communication and work
  style, personal details they revealed, and expectations about how you
  should behave."
- MEMORY.md: "facts about the ENVIRONMENT you operate in — tool quirks,
  project conventions, config gotchas, paths and endpoints that matter."
- "One fact goes to ONE store, never both".
- Grounding: "Save only facts GROUNDED in this conversation ... Never infer
  the user's traits, skill level, role, mood or preferences from topic, tone
  or tools used, and never turn a one-off request into a standing preference
  ... unless the user marked it general ('always', 'from now on',
  'remember')".

Disagreement: the user docs list "Completed task diary entries" and
"Completed work" as things to save in `memory`
(`apps/docs/content/en/user-guide/features/memory.md:142`, `:165`). The tool
schema says SKIP "completed-work logs" (`tools/memory_tool.py:397-398`).
Follow the code.

---

## 5. Learning triggers

### 5.1 Memory nudge (turn counter)

- Config `memory.nudge_interval`, default 10 user turns
  (`hermes_cli/config_defaults.py:1269-1270`, `agent/agent_init.py:1154`).
  0 turns it off. The config comment says to use 0 when an external provider
  extracts memory itself (`hermes_cli/config_defaults.py:1269`).
- `_tick_memory_nudge()` adds 1 per user turn. At the interval it resets to
  0 and marks the memory review due (`agent/turn_context.py:841-850`,
  `:1342`).
- Any `memory` tool call by the model resets the counter
  (`agent/tool_executor.py:742-743`).
- On resume, the counter is rebuilt as `prior_user_turns % interval`
  (`agent/turn_context.py:833-838`).

### 5.2 Skill nudge (tool-iteration counter)

- Config `skills.creation_nudge_interval`, default 10. The default lives in
  code, not in `config_defaults.py` (`agent/agent_init.py:1193-1196`).
- Every model iteration of the tool loop adds 1 when `skill_manage` exists
  (`agent/turn_iteration_prep.py:165-167`).
- A `skill_manage` call resets it (`agent/tool_executor.py:744-745`). A
  review that fires resets it (`agent/turn_finalizer.py:909-910`).
- Due when the counter is at or above the interval
  (`agent/review_signals.py:33-40`). It is decided once per turn
  (`agent/turn_finalizer.py:802-804`).

### 5.3 The background review (the actual learning step)

Mechanism:

- After the reply is delivered, if a review is due, Hermes starts a daemon
  thread that runs a FORKED `AIAgent` on a copy of the conversation
  (`agent/turn_finalizer.py:634-648`, `agent/background_review.py:1-6`,
  `:1471-1499`).
- It does not run when the turn was interrupted, had no final response, or
  the agent has `skip_background_review` (cron), or is a delegated child
  (`agent/turn_finalizer.py:638-643`, `agent/review_signals.py:43-50`).
  Config `auxiliary.background_review.enabled` (default true) switches it
  off (`hermes_cli/config_defaults.py:786-796`).
- It is NOT an injected nudge message in the live chat. The live transcript
  and prompt stay untouched (`agent/background_review.py:3-4`).
- Prompt choice (`agent/background_review.py:1465-1468`): memory and skills
  due = `_COMBINED_REVIEW_PROMPT`; memory only = `_MEMORY_REVIEW_PROMPT`;
  skills only = `_SKILL_REVIEW_PROMPT`.
- Runtime: by default the fork uses the MAIN model and replays the full
  snapshot as warm cache reads. A routed model (other provider/model in
  `auxiliary.background_review`) gets a digest: the last 24 messages
  verbatim, older turns collapsed to short lines
  (`agent/background_review.py:246-248`, `:408-438`, `:1342`).
- Limits: 16 iterations; input-token budget = 75 % of the fork's window,
  capped at 600,000, fallback 120,000; config `max_input_tokens` overrides
  (`agent/background_review.py:249-258`).
- Isolation: `skip_memory=True` (no external provider), persistence off,
  nudge intervals 0, no MCP refresh. It shares the parent's `MemoryStore`
  object (`agent/background_review.py:1031-1039`, `:1109-1120`).
- Tools: the fork ADVERTISES the parent's tools, but a dispatch-side
  whitelist allows only the `skills` toolset (`skills_list`, `skill_view`,
  `skill_manage`), plus `memory` ONLY when a memory review is due, plus
  `read_file` and `search_files`, plus any `extra_tools` from config
  (`agent/background_review.py:1223-1263`). The prompt ends with "You can
  only call memory and skill management tools. Other tools will be denied at
  runtime" (`agent/background_review.py:1336-1341`).
- Memory writes from the fork: `add` only; `patch`/`remove` are staged for
  approval (`tools/memory_tool.py:179-221`).
- Skill writes from the fork: always security-scanned
  (`tools/skill_manager_tool.py:59-62`). Read-before-write is enforced: the
  fork must `skill_view` the target in this review before a patch
  (`tools/skill_manager_guards.py:213-219`).
- Notifications: `display.memory_notifications` = off / on (default) /
  verbose (`hermes_cli/config_defaults.py:844-845`).
- Manual trigger: `/refine [focus]` runs the same review on request; the
  focus text is appended (`agent/background_review.py:1488-1492`,
  `gateway/session_refine.py:90`).

Prompt excerpts:

- Memory: "Review the conversation above and consider saving to memory if
  appropriate. ... If nothing is worth saving, just say 'Nothing to save.'
  and stop." (`agent/background_review.py:467-472`).
- Skills: "Review the conversation above and update the skill library. Be
  ACTIVE — most sessions produce at least one skill update, even if small. A
  pass that does nothing is a missed learning opportunity, not a neutral
  outcome." (`agent/background_review.py:532-535`).
- Signals: "User corrected your style, tone, format, legibility, or
  verbosity. Frustration signals like 'stop doing X' ... are FIRST-CLASS
  skill signals, not just memory signals." and "A skill that got loaded or
  consulted this session turned out to be wrong, missing a step, or outdated.
  Patch it NOW." (`agent/background_review.py:540-551`).
- Preference order: 1 update a loaded skill, 2 update an existing umbrella,
  3 add a support file (`references/`, `templates/`, `scripts/`), 4 create a
  new class-level umbrella. Names must not be a PR number, error string or
  session artifact (`agent/background_review.py:552-583`).
- Lesson shape (`_LESSON_LAYER_BLOCK`): procedure first; "A pitfall is a
  generalizable rule + one clause of WHY"; no PR numbers or dates; one rule
  per lesson; do not duplicate AGENTS.md or tool schemas; "Fix the skill in
  place when it is wrong" (`agent/background_review.py:477-504`).
- Do NOT capture (`_DO_NOT_CAPTURE_BLOCK`): environment-dependent failures,
  negative claims about tools ("X tool is broken"), transient errors,
  one-off task narratives, unresolved failures written up as a workflow
  (`agent/background_review.py:507-530`).
- Never delete a skill in the review; report overlaps for the curator
  (`agent/background_review.py:597-598`).

### 5.4 Flush before compression and at session end

- I found NO built-in LLM "memory flush" for MEMORY.md/USER.md before
  compaction at this commit. The pre-compression hook calls only the
  EXTERNAL provider's `on_pre_compress()`, and its result goes into the
  compaction summary (`agent/conversation_compression.py:2781-2814`,
  `:3717`, `agent/memory_manager.py:749-787`).
- Config `compression.checkpoint_required` (default false) makes compaction
  fail closed unless the external provider completes a checkpoint
  (`hermes_cli/config_defaults.py:566-568`).
- At `/new`, the CLI hands the old transcript to the external provider's
  `on_session_end` (`hermes_cli/cli_session_mixin.py:532-573`). With no
  external provider, nothing extra runs.
- After compaction, the rebuilt prompt includes this session's memory
  writes (section 2.2).

### 5.5 Periodic reflection: the curator

- Background maintenance of AGENT-CREATED skills. It runs when the agent is
  idle and the last run is old enough; there is no cron daemon
  (`agent/curator.py:1-6`).
- Defaults: `interval_hours` 168 (7 days), `min_idle_hours` 2,
  `stale_after_days` 14, `archive_after_days` 30, `consolidate` false (no LLM
  pass unless enabled), backups keep 2 (`hermes_cli/config_defaults.py:1441-1469`).
- It never deletes; it archives to `skills/.archive/`. Pinned skills are
  exempt (`agent/curator.py:3-6`).

---

## 6. Session search

- Storage: SQLite `state.db` per profile. Table `messages_fts` is an FTS5
  virtual table over `content`, `tool_name`, `tool_calls`
  (`persistence/sqlite/_schema_ddl.py:784-790`). A trigram FTS table also
  exists (`persistence/sqlite/admin/_maintenance.py:423`).
- No LLM: "No LLM calls — every shape returns actual DB messages"
  (`tools/session_search_tool.py:10`). The old aux-model summary is gone
  (`hermes_cli/config_defaults.py:762`).
- Tool `session_search`, toolset `session_search`
  (`tools/session_search_tool.py:1200-1210`). Schema
  (`tools/session_search_tool.py:1058-1195`), no required params:
  `query`, `limit` (max 10), `sort` (`newest`|`oldest`), `detail`
  (`adaptive`|`full`), `after`, `before` (ISO or `7d`/`24h`/`2w`),
  `exclude_session_ids` (max 20), `session_id`, `around_message_id`,
  `window` (default 5, 1..20), `role_filter`, `profile`.
- Five shapes, picked by the args (`tools/session_search_tool.py:3-9`,
  `:967-996`): discovery (`query`), scroll (`session_id` +
  `around_message_id`), search inside a session (`query` + `session_id`),
  read (`session_id` alone), browse (no args).
- Defaults and limits:
  - discovery limit 3, browse limit 10, clamp 1..10
    (`tools/session_search_tool.py:979`);
  - FTS scan of 300 rows, results deduplicated by compression lineage
    (`tools/session_search_tool.py:66`, `:610-616`);
  - adaptive detail fully hydrates only the top result
    (`tools/session_search_tool.py:1112-1115`);
  - read: head 20 + tail 10 messages, 2,000 chars per message
    (`tools/session_search_tool.py:53`, `:795-804`);
  - scroll: 1,500 chars per tool row, 8,000 per text row
    (`tools/session_search_tool.py:56`);
  - tool-call args preview 200 chars, 2,000 for the anchor
    (`tools/session_search_tool.py:59`);
  - snippet 100 chars before and 200 after the hit
    (`tools/session_search_tool.py:482`);
  - default role filter `user,assistant` (`tools/session_search_tool.py:1177-1180`);
  - hidden sources `kanban`, `subagent`, `tool`; `cron` sessions rank lower
    (`tools/session_search_tool.py:33-44`).
- Compaction summaries carry `session_search` pointers in "lean" tail mode
  (`hermes_cli/config_defaults.py:582-586`).

---

## 7. Skills

### 7.1 Layout

- `~/.hermes/skills/<category>/<name>/SKILL.md`. Category is optional and is
  one directory name (`tools/skill_manager_tool.py:233-241`, `:153-163`,
  `tools/skills_sync.py:63-64`). `skills.create_dir` can move new skills
  elsewhere (`hermes_cli/config_defaults.py:1399-1401`).
- Support directories: `references/`, `templates/`, `scripts/`, `assets/`
  (`tools/skill_manager_tool.py:133`, `tools/skills_tool.py:1-5`).
- More roots: `skills.external_dirs` (read-only), and trusted project dirs
  `<root>/.hermes/skills/` and `<root>/.agents/skills/` with top precedence
  (`hermes_cli/config_defaults.py:1394-1406`, `agent/prompt_builder.py:1430-1440`).
- Sidecar files: `.usage.json` (usage stats), `.curator_ledger.jsonl` (audit
  ledger), `.archive/` (`tools/skill_usage.py:1-6`, `tools/skill_ledger.py:84-85`).

### 7.2 Frontmatter

- Required: `name`, `description`; a non-empty body after the closing `---`
  (`tools/skill_manager_tool.py:166-190`).
- Optional (docs): `version`, `author`, `license`, `platforms`,
  `metadata.hermes.{tags, related_skills, requires_toolsets, requires_tools,
  fallback_for_toolsets, fallback_for_tools, config, blueprint}`,
  `required_environment_variables`
  (`apps/docs/content/en/developer-guide/creating-skills.md:44-77`).
- agentskills.io fields: `compatibility` and `metadata` pass through
  `skill_view`; `tags`/`related_skills` read from `metadata.hermes.*` first
  (`tools/skills_tool.py:804-808`, `:856-859`).

### 7.3 Progressive disclosure

1. System prompt: the `## Skills` index lists name + description per
   category inside `<available_skills>` (`agent/prompt_builder.py:1308-1372`).
   The description is cut to `skills.index_desc_limit`, default 60 chars,
   range 60..1024 (`hermes_cli/config_defaults.py:1398`,
   `agent/skill_utils.py:807`, `:814-824`).
2. `skill_view(name)` returns SKILL.md plus a `linked_files` dict
   (`tools/skills_tool.py:880-897`).
3. `skill_view(name, file_path)` returns one linked file
   (`tools/skills_tool.py:890-893`).

Index text: "Before replying, scan the skills below. If a skill matches or is even
partially relevant to your task, you MUST load it with skill_view(name) and
follow its instructions." and "If a skill has issues, fix it with
skill_manage(action='patch').\nAfter difficult/iterative tasks, offer to save
as a skill. If a skill you loaded was missing steps, had wrong commands, or
needed pitfalls you discovered, update it before finishing."
(`agent/prompt_builder.py:1352-1365`).

After compaction, a pruned `skill_view` body becomes a `[SKILL_PRUNED]`
marker; the summary tells the agent to reload it
(`agent/context_compressor_tail.py:120-126`).

### 7.4 skill_manage

- Schema: one required `operations` array; each item is a per-action shape
  with `additionalProperties: false` (`tools/skill_manager_tool.py:911-976`):
  - `create`: `name`, `content` (full SKILL.md), optional `category`;
  - `patch`: `name`, `old_string`, `new_string`, optional `replace_all`,
    `file_path`;
  - `patch` with `content` only: full SKILL.md rewrite (legacy `edit`);
  - `write_file`: `name`, `file_path`, `file_content`;
  - `remove_file`: `name`, `file_path`;
  - `delete`: `name`, optional `absorbed_into` (curator only).
- Handlers: `create`, `edit` (legacy alias), `patch`, `delete`, `write_file`,
  `remove_file` (`tools/skill_manager_tool.py:762-780`).
- Batch is atomic: a failure rolls every touched skill back
  (`tools/skill_manager_tool.py:874-882`).
- `patch` uses the same fuzzy matcher as the file patch tool; unique match
  unless `replace_all` (`tools/skill_manager_tool.py:555-606`).
- Description guidance in the schema: "max 60 chars, 'Use when <trigger>.
  <behavior>.', never the category name ... Write lessons, not logs"
  (`tools/skill_manager_tool.py:874-888`).

Validation and limits:

- Name: max 64 chars, regex `^[a-z0-9][a-z0-9._-]*$`
  (`tools/skill_manager_tool.py:128`, `:132`, `:140-150`).
- Frontmatter `description`: max 1,024 chars
  (`tools/skill_manager_tool.py:129`, `:185-187`). A NEW or CHANGED
  description must also fit the index width (default 60)
  (`tools/skill_manager_tool.py:193-205`, `:445`).
- SKILL.md (and patched files): max 100,000 chars
  (`tools/skill_manager_tool.py:130`, `:208-214`).
- Support file: max 1 MiB (`tools/skill_manager_tool.py:131`, `:657-658`).
- Create fails when the name already exists
  (`tools/skill_manager_tool.py:504-505`).
- An advisory linter warns on `incident-log-shape`, `references-sprawl` (more
  than 60 files), `oversized-body` (about 24k chars). It never blocks
  (`apps/docs/content/en/user-guide/features/skills.md:640-645`,
  `tools/skill_manager_tool.py:473`).
- Per-skill mutation lock (`tools/skill_manager_tool.py:845-848`).
- Approval gate `skills.write_approval` (default false): skills always
  stage, never prompt inline (`hermes_cli/config_defaults.py:1426-1429`,
  `tools/skill_manager_tool.py:832-838`).
- Audit ledger with before/after hashes, max 5 MiB
  (`hermes_cli/config_defaults.py:1430-1438`).

Security scan of agent-written skills:

- `skills.guard_agent_created` default FALSE. Foreground agent writes are not
  scanned by default; background-review writes are always scanned
  (`hermes_cli/config_defaults.py:1417-1420`, `tools/skill_manager_tool.py:50-62`).
- Scanner: `tools/skills_guard.py`, `SCANNER_VERSION = "skills-guard-v18"`.
  `THREAT_PATTERNS` holds about 134 regexes in categories such as
  exfiltration, injection, persistence, obfuscation, supply_chain,
  network, destructive, execution, credential_exposure,
  privilege_escalation, traversal, mining
  (`tools/skills_guard.py:26`, `:185-575`).
- Policy for `agent-created`: safe = allow, caution = allow, dangerous =
  "ask" (a tool error; the agent retries without the flagged text)
  (`tools/skills_guard.py:35-42`, `tools/skill_manager_tool.py:65-83`).
- A blocked scan rolls the write back (`tools/skill_manager_tool.py:435-460`).

### 7.5 When the agent is told to create or patch a skill

- Foreground: `SKILLS_GUIDANCE` ("When you work out a non-trivial workflow,
  record it with skill_manage") and the index lines "After difficult/iterative
  tasks, offer to save as a skill" and "update it before finishing"
  (`agent/prompt_builder.py:264`, `:1363-1365`). The docs restate this as:
  multi-step workflow, a dead end with a found fix, a user correction
  (`apps/docs/content/en/user-guide/features/skills.md:618-624`).
- There is no hard "5+ tool calls" rule in the prompt any more
  (`agent/prompt_builder.py:248-264`). The numeric trigger is the skill
  nudge: 10 tool iterations without a `skill_manage` call (section 5.2).
- Background: the skill review (section 5.3) tells the model to patch a
  loaded skill that was wrong, NOW.
- Memory routing: user preferences about HOW to do a task go into the skill,
  not memory (`agent/prompt_builder.py:215-219`,
  `agent/background_review.py:592-596`).

### 7.6 Usage stats and curation

- `.usage.json` per skill: `created_by`, `use_count`, `view_count`,
  `patch_count`, `last_used_at`, `last_viewed_at`, `last_patched_at`,
  `state` (active/stale/archived), `pinned`
  (`tools/skill_usage.py:1-6`, `:34`, `:353-355`).
- `skill_view` bumps view/use counts (`tools/skills_tool.py:905-916`).
  `skill_manage` records create/patch (`tools/skill_manager_tool.py:803-817`).
- Only the background review marks a skill `created_by: agent`; foreground
  creates belong to the user (`tools/skill_manager_tool.py:800-813`).
- The curator ages and archives agent-created skills (section 5.5).

---

## 8. User modelling (Honcho)

- Default: plain built-in USER.md. `memory.provider` is empty =
  "built-in only" (`hermes_cli/config_defaults.py:1271-1273`).
- Honcho is an OPTIONAL external memory provider. It installs from the
  plugin catalog (`plugin-catalog/honcho.yaml:1-5`). It left core; it is
  now maintained by Plastic Labs (`hermes_cli/memory_provider_migration.py:43-46`,
  `apps/docs/content/en/user-guide/features/memory-providers.md:46-57`).
- Only one external provider at a time. Built-in memory stays active beside
  it (`apps/docs/content/en/user-guide/features/memory-providers.md:9`,
  `agent/agent_init.py:1164-1186`).
- What it does: models the user and each AI agent as "peers"; builds a peer
  representation and card from observed messages; offers 5 tools
  (`honcho_profile`, `honcho_search`, `honcho_context`, `honcho_reasoning`,
  `honcho_conclude`) (`apps/docs/content/en/user-guide/features/memory-providers.md:61`,
  `:160-169`).
- Data flow: turns, conclusions and ids go to the Honcho API; on first run it
  uploads MEMORY.md, USER.md and SOUL.md once (`plugin-catalog/honcho.yaml:6`).
- Provider hooks: `system_prompt_block`, `prefetch`, `sync_turn`,
  `on_session_end`, `on_pre_compress`, `on_memory_write` and more
  (`agent/memory_provider.py:147-243`). The provider block sits after the
  built-in blocks (`agent/system_prompt.py:558-572`).

---

## 9. Curation, compaction and memory

- Built-in memory has no automatic compaction. Consolidation is the model's
  job when a write fails (sections 3.5, 4.2).
- The background review may only ADD to memory unattended. Consolidation
  (patch/remove) from it waits for approval (`tools/memory_tool.py:179-221`).
- The docs advise to consolidate above 80 % use
  (`apps/docs/content/en/user-guide/features/memory.md:203`).
- Context compaction: `compression.threshold` 0.50 of the window (models
  under 512K are floored at 0.75), `tail_mode: lean`, `protect_last_n` 20
  (`hermes_cli/config_defaults.py:564-590`).
- Interplay: compaction rebuilds the system prompt and reloads memory, so
  memory written earlier in the session enters the prompt then
  (`agent/conversation_compression.py:2991-3021`). External providers get
  `on_pre_compress` (section 5.4).
- Skill curation is the curator (section 5.5). User tools: `hermes journey`
  lists, edits and deletes learned skills and memory chunks
  (`apps/docs/content/en/user-guide/features/memory.md:263-281`).

---

## 10. Config keys and defaults

| Key | Default | Citation |
|---|---|---|
| `memory.memory_enabled` | true | `hermes_cli/config_defaults.py:1260` |
| `memory.user_profile_enabled` | true | `hermes_cli/config_defaults.py:1261` |
| `memory.write_approval` | false | `hermes_cli/config_defaults.py:1266` |
| `memory.memory_char_limit` | 2200 | `hermes_cli/config_defaults.py:1267` |
| `memory.user_char_limit` | 1375 | `hermes_cli/config_defaults.py:1268` |
| `memory.nudge_interval` | 10 (user turns) | `hermes_cli/config_defaults.py:1270` |
| `memory.provider` | "" (built-in only) | `hermes_cli/config_defaults.py:1273` |
| `skills.creation_nudge_interval` | 10 (tool iterations, code default) | `agent/agent_init.py:1194-1196` |
| `skills.index_desc_limit` | 60 (60..1024) | `hermes_cli/config_defaults.py:1398` |
| `skills.guard_agent_created` | false | `hermes_cli/config_defaults.py:1420` |
| `skills.write_approval` | false | `hermes_cli/config_defaults.py:1429` |
| `skills.auto_load` | [] | `hermes_cli/config_defaults.py:1410` |
| `auxiliary.background_review.enabled` | true | `hermes_cli/config_defaults.py:796` |
| `display.memory_notifications` | on | `hermes_cli/config_defaults.py:844-845` |
| `curator.enabled` | true | `hermes_cli/config_defaults.py:1446` |
| `curator.consolidate` | false | `hermes_cli/config_defaults.py:1453` |
| `context_file_max_chars` | unset (dynamic) | `agent/prompt_builder.py:1061-1064` |
| `context_file_read_timeout` | 5 s | `agent/prompt_builder.py:43-51` |
| `compression.threshold` | 0.50 | `hermes_cli/config_defaults.py:576` |
| `compression.checkpoint_required` | false | `hermes_cli/config_defaults.py:568` |

---

## Numbers at a glance

| Item | Value | Citation |
|---|---|---|
| Default SOUL.md size | 663 chars, one paragraph | `hermes_cli/default_soul.py:9-17` |
| MEMORY.md limit | 2,200 chars (about 800 tokens) | `hermes_cli/config_defaults.py:1267` |
| USER.md limit | 1,375 chars (about 500 tokens) | `hermes_cli/config_defaults.py:1268` |
| Chars per token (memory comments) | 2.75 | `hermes_cli/config_defaults.py:1267-1268` |
| Entry delimiter | `"\n§\n"` | `tools/memory_tool_store.py:25` |
| Memory header separator | 46 x `═` | `tools/memory_tool_store.py:681` |
| Failed consolidations per turn before terminal result | 3 | `tools/memory_tool_store.py:185` |
| Closest-entry hints on no match | up to 3, overlap >= 30 % | `tools/memory_tool_store.py:120` |
| Threat scan chunk | 65,536 chars | `approval/threat_patterns.py:20` |
| Context file cap floor | 20,000 chars | `agent/prompt_builder.py:1043` |
| Context file cap ceiling | 500,000 chars | `agent/prompt_builder.py:1050` |
| Context file cap share of window | 6 % (x 4 chars per token) | `agent/prompt_builder.py:1049`, `agent/model_metadata.py:2280` |
| Truncation head / tail | 70 % / 20 % | `agent/prompt_builder.py:1044-1045` |
| Context file read timeout | 5 s | `agent/prompt_builder.py:43` |
| Subdirectory hint cap | 32,000 chars per file | `agent/subdirectory_hints.py:26` |
| Subdirectory ancestor walk | 5 levels | `agent/subdirectory_hints.py:29` |
| Memory nudge interval | 10 user turns | `hermes_cli/config_defaults.py:1270` |
| Skill nudge interval | 10 tool iterations | `agent/agent_init.py:1194-1196` |
| Review fork max iterations | 16 | `agent/background_review.py:249` |
| Review input budget | 75 % of window, cap 600,000, fallback 120,000 tokens | `agent/background_review.py:256-258` |
| Routed review digest tail | last 24 messages verbatim | `agent/background_review.py:408` |
| Background work wait at turn start | 120 s | `agent/background_review.py:30` |
| session_search discovery limit | 3 (max 10) | `tools/session_search_tool.py:979`, `:1097` |
| session_search browse limit | 10 | `tools/session_search_tool.py:979` |
| session_search FTS scan | 300 rows | `tools/session_search_tool.py:66` |
| session_search scroll window | 5 (1..20) | `tools/session_search_tool.py:1164-1173` |
| session_search excluded ids | max 20 | `tools/session_search_tool.py:68` |
| session_search read | head 20 + tail 10, 2,000 chars per message | `tools/session_search_tool.py:53`, `:795` |
| session_search scroll caps | 1,500 (tool) / 8,000 (text) chars | `tools/session_search_tool.py:56` |
| Skill name | max 64 chars, `^[a-z0-9][a-z0-9._-]*$` | `tools/skill_manager_tool.py:128`, `:132` |
| Skill description (frontmatter) | max 1,024 chars | `tools/skill_manager_tool.py:129` |
| Skill description (index, new or changed) | 60 chars default (60..1024) | `agent/skill_utils.py:807`, `tools/skill_manager_tool.py:193-205` |
| SKILL.md size | max 100,000 chars | `tools/skill_manager_tool.py:130` |
| Skill support file | max 1 MiB | `tools/skill_manager_tool.py:131` |
| Linter `references-sprawl` | more than 60 files (warn) | `apps/docs/content/en/user-guide/features/skills.md:642-643` |
| Linter `oversized-body` | about 24k chars (warn) | `apps/docs/content/en/user-guide/features/skills.md:643` |
| Skills guard patterns | about 134 regexes | `tools/skills_guard.py:185-575` |
| Skill ledger size | 5 MiB | `hermes_cli/config_defaults.py:1438` |
| Skills prompt LRU | 32 entries | `agent/prompt_builder.py:1087` |
| Curator interval | 168 h (7 days) | `hermes_cli/config_defaults.py:1447` |
| Curator idle requirement | 2 h | `hermes_cli/config_defaults.py:1448` |
| Curator stale after | 14 days | `hermes_cli/config_defaults.py:1449` |
| Curator archive after | 30 days | `hermes_cli/config_defaults.py:1450` |
| Curator backups kept | 2 | `hermes_cli/config_defaults.py:1467` |
| Compression threshold | 0.50 (floored at 0.75 under 512K windows) | `hermes_cli/config_defaults.py:573-576` |
| Compression protect_last_n | 20 messages | `hermes_cli/config_defaults.py:590` |

---

## Gap table: Chuk Sidekicks vs Hermes

"Before" is the state before CHAT-279 (2026-12-11). "After" is the rebuild.
Code paths are under `agents/runtime/src/chuk_agents_runtime/` unless noted.

| Topic | Hermes | Before | After (CHAT-279) |
|---|---|---|---|
| Persona file | `SOUL.md`, frozen per session, first prompt tier | `memory/soul.md`, frozen, in the memory block | Same file and name (the app shows it). New seed text (`data/soul.md`). The old default is replaced on migration; a template or user soul stays. |
| Context / house rules | `AGENTS.md` chain from the project, 20k+ chars | `memory/agents.md` = roster of other agents | `agents.md` = house rules + roster (Hermes AGENTS.md role). New seed (`data/agents.md`). Project files (`AGENTS.md`/`CLAUDE.md` in sub-folders) stay with `project_rules.py`. |
| Agent notes | `MEMORY.md`, 2,200 chars, `§` entries | none (only the Mem0/Hindsight store) | `memory/MEMORY.md`, 2,200 chars, `\n§\n` (`memory_files.py`). |
| User profile | `USER.md`, 1,375 chars, `§` entries | `USER.md` with 3 sections (1,500 / 800 / 600) + `user_notes.json` ledger + pending candidates | `USER.md`, 1,375 chars, `§` entries. Standing orders are entries with the prefix `Standing order:`, the style note `Writing style:`. Ledger and candidates are gone. |
| Prompt injection | Frozen snapshot, header with usage %, 46 x `═` | Frozen snapshot of soul/agents/USER.md + notes | Same as Hermes: `MemoryStore.snapshot()` = soul.md, agents.md, MEMORY block, USER block, with usage. A write shows from the next session. |
| Memory tool | `memory(target, operations[add/patch/remove])`, atomic batch, budget on the result, tolerant `old_text`, 3 failures per turn then stop | `memory` with 12 verbs (`profile_set`, `remember`, `approve`, ...) | Same shape and rules as Hermes (`memory_files.py`). The tool is core (not deferred). The old shape (`action=add` + `text`, `search`, `list`) still reaches the semantic store. |
| Write scan | Strict threat scan on write and at load (`[BLOCKED]` in the snapshot) | Injection scan on USER.md writes | Injection scan, secret patterns, invisible characters; `[BLOCKED: ...]` at load, the file keeps the entry. Plus our CHAT-180 rule: a USER.md entry may only name an address, link or long number that the user typed. |
| Learning trigger (memory) | Nudge every 10 user turns, reset by a `memory` call; forked review after the answer | Per-turn note extractor (one aux call per turn, user text only) + opt-in post-task review with candidates | Nudge every 10 user turns (`background_review.learning_due`), reset by the agent's own `memory` call. One aux call when due. The per-turn note extractor is gone. |
| Learning trigger (skills) | Nudge every 10 tool iterations, reset by `skill_manage` | Opt-in review (env), skill only as a card for the user | Nudge every 10 model rounds, reset by `skill_manage`. On by default (`AGENTS_BACKGROUND_REVIEW=0` turns it off). |
| Review writes | Fork with the memory and skill tools; unattended memory review may only `add` | Candidates wait for the user's yes; skill = card | Memory: `add` only, direct. Skill: written at once by `DirectSkillSink` (`skill_manage.py`), pinned to the text the review saw. `AGENTS_SKILL_PROPOSALS=1` brings the card back. |
| Review mechanism | Forked agent with tools, up to 16 rounds | One aux call, JSON answer | One aux call, JSON answer (kept: cheaper, testable). The prompt carries the Hermes routing, grounding and do-not-capture rules in our words. |
| Skill writes by the agent | `skill_manage`: create, patch, edit, write_file, remove_file, delete | `propose_skill` card only; "never write into skills/" | `skill_manage` with the same actions (`skill_manage.py`). Delete archives. Built-in seed skills are protected. `edit` needs a read first. Scrubbed and scanned. |
| Skill fix during use | Prompt rule: patch a wrong skill before you finish | CHAT-183 self-fix as a card | Prompt rule + self-fix through `DirectSkillSink` (written at once). |
| Skill format and disclosure | agentskills.io SKILL.md, index, `skill_view`, support files | Same (catalogue, `skill` tool, support files) | Unchanged. |
| Skill curation | Curator every 7 days, archive after 30 | `skill_curator.py` (opt-in, 30 days) | Unchanged. |
| Session search | `session_search` over SQLite FTS5 | `search_chats` over SQLite FTS5 (3 tokenizers) | Unchanged; the prompt and the memory tool point to it. |
| External provider | Optional (Honcho, Mem0, ...), one at a time | Mem0 or Hindsight always on (recall + retain) | Kept as our "external provider": recall at task start, retain per turn, `memory_search` / `memory_add` (deferred). |
| Migration | n/a | n/a | `memory_migrate.py`: backup to `memory/.backup/layout1-<time>/`, convert sections and notes, all notes to `memory/legacy/user_notes.md`, marker `memory/.layout`. |

Deliberate differences from Hermes:

- The review is one JSON call, not a forked agent loop. It costs one aux call
  and needs no tool loop on the host.
- `MEMORY.md` / `USER.md` live in the agent's workspace (`memory/`), one set
  per Sidekick, not in `~/.hermes`.
- The CHAT-180 target rule on USER.md entries is ours. Hermes has no such
  rule.
- The semantic store (Mem0 / Hindsight) stays on. Hermes runs without one by
  default.
