# Sidekick memory audit, 2026-12-22

Scope: what exists today. Read-only: code, docs and offline tests.
"Not verified" marks a point that this audit did not prove.

Short paths: `R/` = `agents/runtime/src/chuk_agents_runtime/`,
`H/` = `agents/host/src/chuk_agents_host/`,
`T/` = `lib/features/assistant/transfer/`.

## 1. Write path and recall path

There are two separate stores.

**Curated files** in `<workspace>/memory/`: `MEMORY.md` (2,200 characters)
and `USER.md` (1,375 characters). The prompt gets them once per session. See
`PERSONAL_MEMORY.md`. The `memory` tool, the background review and the import
write them.

**Semantic store.**

- The default backend is Hindsight. The other choice is `mem0`
  (`agents/common/chuk_agents_config/src/chuk_agents_config/schema.py:572-574`,
  `R/memory.py:895`). The setting of the installed host was not checked.
- Version: `hindsight-api-slim[embedded-db]==0.10.2`
  (`agents/memory/pyproject.toml:17`). Mem0 has only a floor, `>=0.1.0`
  (`agents/runtime/pyproject.toml:12`).
- Vector store: embedded Postgres with pgvector, in
  `<state_home>/hindsight/` (`agents/memory/README.md`). Mem0 uses an embedded
  Qdrant in the workspace.
- Embeddings: `qwen3-embedding-8b`, 1024 dimensions (`R/memory.py:80-81`,
  `R/memory_gateway.py:79`), through the loopback gateway to
  `POST /v1/embeddings` (`api_server/routers/ai/embeddings.py:64,191`).
- Extraction model: `deepseek/deepseek-v4.1-flash-1017`
  (`R/memory_gateway.py:74`).

**Write.** After a task, the loop calls `_observe_turn` (`R/loop.py:1372`,
`R/runtime.py:1443`). One turn becomes one document `turn:<uuid>`
(`R/memory_hindsight.py:455-480`). Each side is cut at 6,000 characters
(`R/memory.py:196`). The write goes to a background queue of 256
(`R/memory_hindsight.py:80`). `memory_add` writes `note:<uuid>` (`:313-324`).

**Recall.** It starts beside the run. By default the first model call waits
0 ms for it, and a later round of the run takes a late answer
(`R/runtime.py:1306-1314`). It returns at most 5 facts and 1,200 characters
(`R/memory.py:176,183`). The Hindsight request uses budget `low` and 800 tokens
(`R/memory_hindsight.py:229-230`). `memory_search` uses budget `mid` and
2,048 tokens (`:333-334`).

**Failure.** Memory is best-effort. A failed search gives an empty list with
`status: search_failed`. An absent service gives `memory_unavailable`
(`R/memory_hindsight.py:356-381`). There is no change to the other backend.
Automatic writes stop above 500 pending operations
(`R/memory_hindsight.py:439`, `agents/memory/README.md`). The gateway permits
20 requests per minute (same README).

## 2. Duplicates and contradictions

| Store | Duplicate | Contradiction |
|---|---|---|
| `MEMORY.md`, `USER.md` | An exact repeat is a no-op | The agent must patch or remove the entry. The review can only add (`R/background_review.py:25,506`) |
| `imported_notes.md` | Checked in one import and against USER.md only | Both lines stay |
| Hindsight | New id per turn and note, so our code finds no repeat | Left to Hindsight (`observation_scopes="shared"`, `R/memory_hindsight.py:480`). Not verified |
| Mem0 | Left to Mem0 (`R/memory.py:595`) | Left to Mem0. Not verified |

Provenance is partial. A Hindsight item has a source, a timestamp, and for a
turn the tags `session:` and `connector:` (`R/memory_hindsight.py:105-113,297-305`).
But search and list return only `text` (`:365-381`). The agent therefore sees
no date, no source and no id. Our code sets no "valid from / valid to". The
file entries have no metadata.

## 3. Import

The app reads the export on the device. A model distils user lines into
items. The user reviews them. Then the app sends `memory_import`.

- **Semantic store: nothing.** `_import` calls only `import_reviewed` and
  `_write_archive` (`H/memory_transfer.py`).
- **USER.md:** profile and instructions, then the notes that fit
  (`R/memory_migrate.py:313`).
- **`imported_notes.md`:** all other notes, with a pointer in MEMORY.md
  (`:362-369`).
- **`imported/<source>/*.md`:** the optional raw chats
  (`H/memory_transfer.py:53`). No code was found that indexes them.

**3,000 chats.** Lines are sorted newest first (`T/export_parsers.dart:580`).
The distiller sends at most 120,000 characters, in chunks of 20,000
(`T/import_distiller.dart:32`). It stops at the first line that does not fit.
Older content gets no distillation, but it can go into the archive.

**Limits.** Profile and instructions: 4,000 characters each. Archive file:
1,100,000 characters (`H/memory_transfer.py:54-56`). Archive frame: 400 KiB
(`T/sidekick_memory_transfer.dart:32`).

**Resume.** Distillation state is in memory in the controller. No resume code
was found there. The transport was not read in full.

**Idempotence.** Archive files are idempotent: the name comes from date, title
and chat id. `imported_notes.md` is not (see bug 1).

## 4. Where topic documents fit

Smallest change: put `memory/topics/<folder>/<topic>.md` beside `MEMORY.md`,
with one small `INDEX.md`.

- `MemoryStore.snapshot()` (`R/memory.py:449`) can add the index to the prompt,
  with its own budget.
- The `memory` tool can get a third target. Its patch rules, scans and owner
  proof can be used again.
- Hindsight can index each section with a stable `document_id`. The Mem0 import
  already uses stable ids so that a second run replaces the first
  (`R/memory_hindsight.py:709-727`).
- A consolidation step can use the review trigger. It must be able to patch,
  thus the "add only" rule needs a decision.

What the app shows today:

- The workspace file view has a `memory` group
  (`lib/features/agents/files/workspace_files.dart:14-17`). It groups files; it
  is not a topic view.
- The transfer page imports and exports (`T/sidekick_transfer_page.dart`).
- `embedding_settings_page.dart` is for settings. It was not read in full.

Frame pattern: use `memory_import` / `memory_export` again. They have an
`agent_id`, a `transfer_id`, one answer type `memory_transfer`
(`H/memory_transfer.py:46-49`) and one dispatch point (`H/host.py:2979`). Add
list, read and write frames there. The host also pushes `dashboard_state`
(`H/host.py:3240`); this is the pattern for live updates.

Home can show a small summary widget. Do not make it the memory source: it is
one HTML document per user, and memory belongs to an agent on a host.

## 5. Encryption and privacy

- **On the host:** plaintext is the current design. The files are in the
  workspace. The Hindsight data is outside it, and no sandbox mounts it.
- **To `api.chuk.chat`:** turn text for extraction and embeddings. The README
  permits no other target for the account token. The server thus processes
  plaintext; do not call memory processing "zero knowledge".
- **To Supabase:** only sealed data, as chats and Home do
  (`docs/HOME_HTML.md:88`). Plain topic names, facts or vectors must not go
  there. No sync of the memory store to Supabase was seen; this was not an
  exhaustive search.
- **Logs:** no memory content.

## 6. Tests and evals

Offline run: `agents/runtime/.venv`, `pytest -k memory tests`:
**136 passed, 0 failed**, exit code 0. The first run was stopped by a 110 s
limit of the audit; the second run had a longer limit. The tests in
`agents/memory/tests` and the Dart tests were not run.

Not run, because they need a live login or cost money:
`live_memory_hindsight.py`, `live_memory_recall.py`, `live_memory_two_tasks.py`,
`scripts/sidekick_eval.py`.

`sidekick_eval.py` runs whole tasks and records the results. The files in
`agents/bench` that name memory were not read. No labelled set was found that
measures recall@k, wrong updates, stale facts or topic filing.

## 7. Gaps, ranked

1. **No topic documents.** There are two small files and one flat bank.
2. **No reconciliation that we control or measure.** The review only adds,
   search hides dates and ids, and there is no validity time.
3. **Bulk import does not reach recall.** The distiller reads 120,000
   characters, and the result goes to files, not to the semantic store.
4. **Long voice notes lose their end.** Each turn is cut at 6,000 characters
   before extraction.
5. **No memory quality eval and no memory dashboard.** Build the eval first.

## Bugs

1. **A second import adds duplicates to `imported_notes.md`.** The code
   compares new notes with USER.md, not with the notes file, and then appends
   (`R/memory_migrate.py:335-369`). Found by reading, not reproduced.
2. **Silent loss of long input.** `_clip_tail` keeps the first 6,000 characters
   and drops the rest (`R/memory.py:971`). The caller gets no signal.
3. **One very long line can stop the distillation.** The loop uses `break`, not
   `continue` (`T/import_distiller.dart`, `chunks`). If the newest line is over
   120,000 characters, no line is sent. Found by reading.
4. **Stale docs.** The header of `R/memory.py` still says that Mem0 is the
   locked choice. `agents/memory/README.md` names `deepseek-v4-flash`; the code
   uses `deepseek-v4.1-flash-1017`.
