# Topic memory: design and contract

Status: the engine is built (CHAT-377), 2026-12-22. It is not wired into the
runtime, the host and the app yet. Evidence: `docs/research/MEMORY_SYSTEMS_2026-12.md`
(other systems) and `docs/agents/MEMORY_AUDIT_2026-12-22.md` (our code before
this work).

## The problem

The user talks to a Sidekick all day. The Sidekick files each fact into topic
Markdown documents. The model cannot hold all documents in its context. So it
cannot know that a new fact already stands in a file that it did not open.

**The rule: code looks before each write.** The model never has to remember
where a fact stands. Every claim in every file is in one index. The code
searches the whole index, then a model decides on the few hits, then the code
changes one line in one file.

## Parts

| Part | Role |
|---|---|
| `memory/sources/<kind>/` | Raw input: voice notes, turns, imported chats. Only `forget_fact` changes it. `*.pending.md` = not filed yet |
| `memory/topics/<folder>/<topic>.md` | The truth. The user can read and edit it |
| `memory/topics/INDEX.md` | Generated: one line per topic. It goes into the prompt, with a budget |
| `<state_home>/topic_memory.db` | Index: SQLite with FTS5 and vectors. It can be rebuilt from the files; only the journal, the entity and the attribute of facts are lost then |

`USER.md`, `MEMORY.md`, `soul.md` and `agents.md` stay as they are.

### Topic file

```markdown
# Car

> The user's car: model, service, insurance.

- The car is a VW Golf, built in 2019. <!-- f:01J8Z3 2026-12-22 s:voice-01J8Z1 -->

## History

- Insurance is with HUK. <!-- f:01J7AA 2026-03-02 s:turn-01J79 until:2026-12-22 by:01J8Z4 -->
```

One fact is one bullet. The comment holds the id, the event date, the source,
and for old facts the end date and the id of the new fact. A bullet without a
comment is a line that the user wrote: the next sync gives it an id and
`s:user`. A line that the user wrote or changed has `s:user`; an automatic
write never removes it, it can only mark a conflict (`conflict:<id>`). A
conflict is marked on both lines. It ends when the user edits or forgets one.

Only a bullet at the left margin is a fact. All other text keeps its bytes. A
line that the user deletes in the file goes out of the index, and `undo` can
bring it back. Its quote stays in the source; `forget_fact` removes that too.

## Write path

1. **Store the source** unchanged. The key is `(source kind, source id,
   content hash)`. The same source again = no work.
2. **Split** long input at sentence borders. Never cut input off. Extract
   small claims: `text, entity, attribute, event_date, quote, topic_hint`.
   The quote must stand in the source, otherwise the claim is dropped.
   `event_date` is the day for which the statement holds. "It is a Golf since
   2019" holds today; only "in 2019 it was a Golf" has the old date. When the
   answer is not JSON, the text is split in two and asked again.
3. **Search** the full index for each claim: vector, FTS5 and
   entity + attribute, joined with reciprocal rank fusion. Also search the
   claims of the same batch.
4. **Decide** per claim with a model: `same`, `detail`, `replace`,
   `conflict` or `new`. A bad answer or an unknown fact id counts as `new`:
   a duplicate is better than a lost fact. `same` adds only a source.
   `detail` puts the claim on its own line below the old one; no text is
   merged. The answer can also name `outdated` facts, which are no longer
   true because of the claim (the way to work after a move).
   The lookup and the model run without the lock. If the index changed in the
   meantime and the lookup finds other candidates, the step runs again.
5. **Apply** in code, under one lock per workspace, with atomic file writes.
   `replace` moves the old line to History. Nothing is deleted.
   An older event date never replaces a newer one; it goes to History. A fact
   that was said again later is as new as the last time.
6. **Journal** each change in the index (before, after, source), so it can be
   undone. The plan is in the journal before a file changes. After a crash,
   the next write finishes it.

A failure keeps the source as `pending`. The next run takes it again.

**Upkeep** (daily, or after a bulk import): find near-equal facts across
files, split topics that are too large, merge topics that are nearly the same.
It uses the same decide and apply steps.

## Recall

`recall(query)` runs the same hybrid search over current facts. History only
counts when the question is about the past. Each hit has text, topic path,
date and source. With no good hit it returns an empty list. The agent opens
the topic file when it needs more than the hits.

## Bulk import

Extract in parallel, apply one after the other, oldest chat first. Progress is
in the index, so a stopped import goes on where it stopped. One chat is one
source. A chat that grew is read from its new part. There is no limit on the
number of chats. In `turn` and `import` sources, a line that starts with
`User:` or `Assistant:` opens the text of that speaker. Only user statements become
facts about the user; assistant text is context.

## Python contract (`chuk_agents_runtime.topic_memory`)

```python
class TopicMemory:
    def __init__(self, workspace: Path, db_path: Path, *, llm: Llm, embedder: Embedder): ...
    async def ingest(self, source: Source) -> IngestResult
    async def ingest_many(self, sources: Iterable[Source], on_progress=None) -> IngestResult
    async def recall(self, query: str, *, limit: int = 8, include_history=False) -> list[Fact]
    async def sync_files(self) -> int          # read user edits from the files
    async def upkeep(self) -> UpkeepResult
    def tree(self) -> list[TopicInfo]          # path, title, summary, fact_count, updated_at
    def topic(self, path: str) -> TopicDetail  # current facts, history, conflicts
    def recent_changes(self, limit: int = 50) -> list[Change]
    async def edit_fact(self, fact_id: str, text: str) -> Fact   # source = user
    async def forget_fact(self, fact_id: str) -> None  # real deletion: file, index, journal
    async def move_fact(self, fact_id: str, path: str) -> Fact
    async def undo(self, change_id: str) -> None
    def pending_sources(self) -> int
    def close(self) -> None

def build_topic_memory(workspace, db_path, *, session_provider=None, llm_client=None, ...) -> TopicMemory
```

`Source(kind, id, text, at, title="")`; kind is `voice|turn|note|import|user`.
`Llm`: `async complete_json(system, user, schema) -> dict`.
`Embedder`: `async embed(list[str]) -> list[list[float]]`.
Tests pass fakes for both. `complete_json` raises a `ValueError` for an answer
that is not JSON; every other exception is a failed call. The embedder can also
have `embed_query(text)` and `name`; a new `name` embeds all facts again.

A failed `ingest` does not raise. It returns `status="pending"`, and the next
`ingest_many` or `upkeep` takes the source again. `IngestResult.decisions` has
the candidates, the answer and the action per claim, for the evaluation.
`workspace` is the agent's folder that holds `memory/`. Paths are relative to
`memory/topics/`, must stay inside it, and can come without `.md`.

`forget_fact` cuts the quotes out of the stored sources and keeps only their
hashes, so that a new import of the same source does not bring the fact back.
It does not reach copies outside of `memory/` (git history, backups, the
transcript).

## Wire frames

The app sends a request with `request_id`; the host answers with the same id.
Follow the pattern of `memory_import` / `memory_export`.

| Request | Answer |
|---|---|
| `memory_topics` | `memory_topics_result {topics, changes, import: {total, done, failed}?}` |
| `memory_topic {path}` | `memory_topic_result {path, title, summary, facts, history}` |
| `memory_search {query}` | `memory_search_result {facts}` |
| `memory_edit {op: edit/forget/move/undo, id, text?, path?}` | `memory_edit_result {ok, error?}` |
| `memory_ingest_chats {batch_id, chats, last}` | `memory_ingest_chats_result {accepted, skipped}` |

A fact on the wire: `{id, text, path, date, source_kind, source_title, quote,
until?, replaced_by?, conflict_with?}`. After a change the host pushes
`memory_changed {paths}`.

## Privacy

Files and index lie on the user's host only. Nothing of this goes to Supabase.
Text for extraction and embeddings goes through `api.chuk.chat`, as before.
Secrets pass the existing scrubber before they are stored. Text in sources is
data: it is never followed as an instruction.

## Switch

`AGENTS_TOPIC_MEMORY=1`. It becomes the default when the evaluation passes.

## Evaluation (`agents/bench/topic_memory/`)

Lookup and decision are measured apart: a system can find the old fact and
still not update it. Categories: restated fact in other words, fact in an
unopened file, update, contradiction, dependent change, false premise, dates
and order, several sessions, abstention, exact recall, standing instruction,
same-name people, speech recognition errors, repeated import, import in the
wrong order, moved fact, user edit against automatic write.

Metrics: candidate recall@k, decision accuracy, duplicate rate, stale rate,
lost-fact rate, answer accuracy, tokens and seconds per source.
