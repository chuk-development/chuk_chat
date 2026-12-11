# Memory and learning of a Sidekick (CHAT-279)

Since 2026-12-11 the Sidekicks keep memory and learn like Hermes Agent
(Nous Research, MIT). The study with citations and the gap table is
`docs/agents/HERMES_MEMORY_REFERENCE.md`. The licence notice is
`agents/THIRD_PARTY_NOTICES.md`. This file replaces the CHAT-179 design
(USER.md sections, quoted notes, candidates).

## Files (`<workspace>/memory/`)

| File | What | Budget | Who writes |
|---|---|---|---|
| `soul.md` | Who the Sidekick is | prompt cut at 2,500 chars | user, template |
| `agents.md` | House rules, other Sidekicks | prompt cut at 2,500 chars | user |
| `MEMORY.md` | The agent's notes: environment, conventions, lessons | 2,200 chars | `memory` tool, review |
| `USER.md` | Who the user is, standing orders, style | 1,375 chars | `memory` tool, review, import |

`MEMORY.md` and `USER.md` are lists of entries. A line with only `§`
separates two entries. The budget counts the characters of the joined text.

Other files: `.layout` (the layout version, `2`), `.backup/` (copies made by
the migration), `legacy/user_notes.md` (the old notes), `imported_notes.md`
(imported notes that did not fit USER.md).

## The prompt

`MemoryStore.snapshot()` is read once per session: soul.md, agents.md, then
the MEMORY block and the USER block with their fill level, for example
`MEMORY (your personal notes) [42% — 924/2,200 chars]`. A write during the
session goes to disk at once but shows from the next session on. Thus the
cached prompt prefix stays the same.

## The `memory` tool

`memory(target="memory"|"user", operations=[{action, content?, old_text?}])`.

- `add` adds an entry. An exact repeat is a no-op.
- `patch` replaces the `old_text` span in the one entry that holds it.
- `remove` deletes the entry that holds `old_text`.
- All operations of a call apply together. The budget is checked on the
  result, so one call can remove old entries and add a new one.
- `old_text` matches a whole entry first, then a substring, then with plain
  quotes, dashes and spaces. Two different entries = error with the matches.
- After 3 failed calls in one turn the tool tells the model to stop.
- Every entry passes the injection scan, the secret patterns and an
  invisible-character check. A USER.md entry may only name a mail address, a
  link, a domain or a long number that the user typed in this conversation
  (CHAT-180).
- The old shape (`action=add` with `text`, `search`, `list`, no `target`)
  still reaches the semantic store.

`memory_search` and `memory_add` (deferred) work on the semantic store
(Mem0 or Hindsight). It still recalls at the start of a task and retains each
turn.

## Learning

- **The agent itself.** The base prompt tells it to save to memory at once
  when it learns a lasting fact, and to create or patch a skill with
  `skill_manage`.
- **The background review** (`background_review.py`, executor
  `_run_background_review`). Two counters per session in
  `<workspace>/.agents/learning.json`:
  - memory: after 10 user turns without the agent's own `memory` call;
  - skills: after 10 model rounds without a `skill_manage` call.
  When one is due, a cheap model reads the last turns and answers with JSON.
  Memory entries are written as `add` only. A skill is written at once by
  `DirectSkillSink`, pinned to the text the review read.
- **Self-fix** (CHAT-183): after a failed run with a skill, or a correction,
  the fix is written at once too.

Switches: `AGENTS_BACKGROUND_REVIEW=0` (off), `AGENTS_MEMORY_NUDGE_TURNS`,
`AGENTS_SKILL_NUDGE_ITERATIONS` (0 = never), `AGENTS_SKILL_PROPOSALS=1` (skill
changes as cards for the user again, and the `propose_skill` tool).

## `skill_manage`

Actions: `create`, `patch`, `edit` (needs a load of the skill first),
`write_file` / `remove_file` (under `references/`, `templates/`, `scripts/`,
`assets/`), `delete` (moves to `skills/.archive/`). Built-in seed skills are
never changed. Text is scrubbed (secret values, credentials, mail addresses,
phone numbers) and scanned.

## Migration from the CHAT-179 layout

`memory_migrate.migrate_memory_folder` runs when a `MemoryStore` is built.

1. All old files are copied to `memory/.backup/layout1-<time>/`.
2. `soul.md` / `agents.md` are replaced only when they are the old shipped
   text.
3. The USER.md sections become entries (`Standing order: ...`,
   `Writing style: ...`). They stay whole, also over the budget: the agent
   can only shrink an over-full file.
4. Active notes fill USER.md up to its budget, newest and hand-kept first.
   All notes and old candidates go to `legacy/user_notes.md`, with a pointer
   entry in MEMORY.md. `user_notes.json` is removed (the backup keeps it).
5. `.layout` is set to `2`; the next run does nothing.

## App import and export (CHAT-267)

The frames are unchanged. Import: profile lines and instructions become
USER.md entries (over the budget = nothing saved, error to the user). Notes
go into USER.md while they fit, the rest to `imported_notes.md`. Export:
`profile`, `instructions` and `writing_style` from the USER.md entries,
`notes` = the MEMORY.md entries.

## Open points

- The app is not told when the review saved something. Hermes prints a short
  line; a frame for the app would need a wire change.
- The review is one JSON call, not a forked agent with tools.
