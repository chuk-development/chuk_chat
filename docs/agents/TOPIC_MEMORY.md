# Topic memory: design and contract

Status: the engine is built (CHAT-377) and wired into the runtime and the host
(CHAT-380), 2026-12-22. Evidence: `docs/research/MEMORY_SYSTEMS_2026-12.md`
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
| `<state_home>/topic_memory/<sidekick>.db` | Index, one per Sidekick: SQLite with FTS5 and vectors. It can be rebuilt from the files; only the journal, the entity and the attribute of facts are lost then |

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
   `detail` puts the claim on its own line below the old one. When the claim has
   every telling word of the old line, the old line grows instead (same id, new
   text); a line of the user never does. The answer can also name `outdated`
   facts, which are no longer true because of the claim (the way to work after
   a move). Only candidates of that claim and never facts of the same source: a
   model ends too much when it sees many facts.
   The lookup and the model run without the lock. If the index changed in the
   meantime and the lookup finds other candidates, the step runs again.
5. **Apply** in code, under one lock per workspace, with atomic file writes.
   `replace` moves the old line to History. Nothing is deleted.
   An older event date never replaces a newer one; it goes to History, also
   when the model says `conflict` and 30 days or more lie between the two. A
   fact that was said again later is as new as the last time.
6. **Journal** each change in the index (before, after, source), so it can be
   undone. The plan is in the journal before a file changes. After a crash,
   the next write finishes it.

A failure keeps the source as `pending`. The next run takes it again.

**Texts without a date.** Nobody knows how old a dropped file is
(`Source(dated=False)`; `at` is then the time after which it can not be
written). Its facts have no date in the topic file and `date: ""` on the wire.
Such a fact never replaces a dated one: the result is a conflict, and the user
settles it. Three things show an order: a date in the text, a statement made after
`at` (newer than the file), and a later version of the same file (newer than the
older version).

**Refused calls** (`route_guard.py`). The server bans an address that sends
refused calls again and again. So all memory calls of the host share one guard. On a 401
one caller renews the token and tries it alone, all others wait. On a 403 the whole
memory pauses: 15 minutes, then twice as long each time, up to 8 hours. After a
pause one single call looks if the route is open. At most 2 chat calls and 2
embedding calls are in flight.

**Upkeep** (daily, or after a bulk import): find near-equal facts across
files, split topics that are too large, merge topics that are nearly the same.
It uses the same decide and apply steps.

## Recall

`recall(query)` runs the same hybrid search over current facts. History only
counts when the question is about the past. Each hit has text, topic path,
date and source. A fact of History also comes when it is clearly nearer to the
question than each current one, with its end date and the fact that ended it:
"Can I still ...?" With no good hit it returns an empty list. The agent opens
the topic file when it needs more than the hits.

## In the host

`topic_service.py` runs all memories of a host on one event loop. An answer
never waits for a write.

- **Turns.** Each turn that the user typed or spoke goes in whole: the end of
  the answer before it, the user's words (also messages sent while the run
  worked), the answer. A run that nobody typed (schedule, mail, job, browser
  panel, subagent) teaches nothing. When the user lets the agent forget a fact,
  the rest of that turn is filed: sentences that name the fact are cut out
  before the source is stored, and each claim that says it is dropped.
- **Retries.** A pending source is tried again after 60 s, then with a growing
  pause up to 1 h, and at the next start.
- **One memory, not two.** While the switch is on, turns do not go to Hindsight or
  Mem0. Two stores that learn from the same turns would give each fact twice.
- **Takeover** (`topic_takeover.py`). Once per Sidekick, after the first start
  with the switch on: every memory in Hindsight and Mem0, `imported_notes.md`
  and `legacy/user_notes.md` becomes a `note` source with its day, a stable id
  (`old-...`) and its connector in the title. USER.md and MEMORY.md are whole in
  every prompt, so they stay out. Nothing is written into the old stores, and
  the sidecar runs only while it is read. A store that can not be read is tried
  at the next start. A memory from a connector that no session has now is left
  out, and a disconnect later deletes what it taught.
- **Until all is filed**, recall also searches the waiting memories, and the
  Hindsight store itself until it is read. An old memory stays out when the
  new memory knows something about it.
- **Forgotten stays forgotten.** `forget` also deletes the statement from the
  waiting memories and the waiting sources. For a store that is not read yet it
  keeps a mark: hashed words and the vector, no text, deleted after the
  takeover. After the takeover the old stores are never read again. Their own
  files still have the statement; it is back when the switch goes off.
- **Lines of the agent.** A line that a tool of the agent writes into
  `memory/topics/` gets `s:agent`, so an automatic write can replace it. A
  background process that writes after its tool has ended is not seen.
- **Recall.** At most 5 facts with topic and date. The first model call waits up
  to 1.2 s for them: the embedding of the question takes 0.7 to 0.9 s, the
  search itself some milliseconds. A later answer goes into the next round.
- **Tools.** `memory_search`, `memory_topic`, `memory_fix` (correct or forget)
  and `memory_ingest_files`. The last two work only in a turn that the user
  typed or spoke.
- **Upkeep.** Once a day per Sidekick, on the clock of `ProactiveManager`, and
  after files were read. Never while files are read.

## Files and ZIPs

There is one way in for everything old: the user drops a file or a ZIP into
the chat and says "put this into your memory". The agent calls
`memory_ingest_files(paths)`. It returns at once. At the end the agent is
called again and tells the user the result.

- Read: Markdown, text, HTML, CSV, JSON, and what anydoc converts (PDF, DOCX,
  and others). No parser per vendor.
- JSON is walked. An object with a role and a text is a message: its
  conversation becomes an `import` source with `User:` and `Assistant:` lines.
  All else, and every document, is a `note`: its statements are facts.
- Only the content gives a date: a line such as `Date: 2026-03-01`, a field of a
  JSON record, a date in the file name. All else is `dated=False`. The time of a
  ZIP entry or a file says when it was saved, not when its statements were true.
  It is only a limit: the text is not newer.
- The source id has no ZIP name and no upload id. So the same file again is no
  work, and of a newer export only the new sentences are read.
- A ZIP is never unpacked to the disk. Limits: 10,000 files, 100 MB per file,
  300 MB in total, a ZIP in a ZIP only once. Links, paths with `..` and
  encrypted files are skipped. The agent names what was skipped and why.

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
    def pending_sources(self, *, id="", prefix="", upto=0, ready=False) -> int
    def close(self) -> None

    # for a host (access.py)
    claim_filter: ClaimFilter | None           # await f(StoredSource, claims) -> claims to file
    def store_source(self, source: Source) -> bool   # on the disk, not filed; False = filed already
    def retry_pending(self) -> int             # new tries for each pending source
    def sources(self, prefix="") -> list[StoredSource]
    def last_source(self) -> int               # StoredSource.number of the newest one
    async def drop_waiting(self, gone) -> int  # gone(text, vector): extracted claims not filed yet
    async def forget_sources(self, refs) -> list[str]
    def is_empty(self) -> bool
    def fact(self, fact_id: str) -> Fact | None
    def conflicts(self) -> list[tuple[Fact, Fact]]
    async def resolve(self, fact_id: str) -> list[str]    # it is right; the others go to History
    async def keep_both(self, fact_id: str) -> list[str]  # both become the user's lines
    async def assign_lines(self, paths, since, source) -> list[str]
    async def vectors(self, texts) -> list[bytes]
    async def query_vector(self, text) -> bytes
    def vector_of(self, fact_id) -> bytes | None
    def nearest(self, vector, limit=1, *, history=True) -> list[tuple[str, float]]

def build_topic_memory(workspace, db_path, *, session_provider=None, llm_client=None, ...) -> TopicMemory
```

`Source(kind, id, text, at, title="", dated=True)`; kind is `voice|turn|note|import|user`.
`Llm`: `async complete_json(system, user, schema) -> dict`.
`Embedder`: `async embed(list[str]) -> list[list[float]]`.
Tests pass fakes for both. `complete_json` raises a `ValueError` for an answer
that is not JSON; every other exception is a failed call. The embedder can also
have `embed_query(text)` and `name`; a new `name` embeds all facts again.

A failed `ingest` does not raise. It returns `status="pending"`, and the next
`ingest_many` or `upkeep` takes the source again. After 5 failures it waits for
`retry_pending()`. A route that is down (`RouteDown`) uses up no try; a request
that the route refuses (`CallRefused`, HTTP 400, 413, 422) and a bad answer do.
`on_progress` gets the counts `new`, `updated`, `same`, `conflicts` and `older`. `IngestResult.decisions` has
the candidates, the answer and the action per claim, for the evaluation.
`workspace` is the agent's folder that holds `memory/`. Paths are relative to
`memory/topics/`, must stay inside it, and can come without `.md`.

`forget_fact` cuts the quotes out of the stored sources and keeps only their
hashes, so that a new import of the same source does not bring the fact back.
It does not reach copies outside of `memory/` (git history, backups, the
transcript).

## Wire frames

The app sends a request with `request_id`; the host answers with the same id.
Follow the pattern of `memory_import` / `memory_export`. The exact frames are in
`docs/WIRE_CONTRACT.md`, "Topic memory".

| Request | Answer |
|---|---|
| `memory_topics` | `memory_topics_result {topics, changes, conflicts, import: {total, done, failed}?}` |
| `memory_topic {path}` | `memory_topic_result {path, title, summary, facts, history}` |
| `memory_search {query}` | `memory_search_result {facts}` |
| `memory_edit {op: edit/forget/move/undo/resolve/keep_both, id, text?, path?}` | `memory_edit_result {ok, error?}` |

A fact on the wire: `{id, text, path, date, source_kind, source_title, quote,
until?, replaced_by?, conflict_with?}`. A topic has `path, title, summary,
fact_count, updated_at`. A change is `{id, kind: added/updated/moved, text,
before?, path, at}`, a conflict `{facts: [a, b]}`. Every request has the
`agent_id`. A refusal is `ok: false` with `error`. After a change the host
pushes `memory_changed {agent_id, paths}`. The host names `topic_memory` in its
capabilities.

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

## Versions (CHAT-423)

When the AI changes a note and that was wrong, the user can bring the old state
back at any time: also when the AI has lost its context, the host was restarted
or the index was rebuilt. The versions do not depend on the index.

- Module `chuk_agents_runtime.memory_versions`. It covers the whole `memory/`
  folder without `sources/`: topics, `INDEX.md` (generated again), `USER.md`,
  `MEMORY.md`, `soul.md`, `agents.md`, the names register.
- Every write makes a version, whoever wrote it. One ingest run of one source
  is one version; a file or ZIP import is one version as a whole.
- A restore is a new version, so it can be undone. It keeps later changes that
  have nothing to do with it. When they collide, it changes nothing and says so.
- `forget` is a real deletion: it also removes the text from all versions. A
  restore never brings a forgotten fact back.

Hook for writers: `versions.write(who, reason, source="")` is a context
manager around the file changes. A change found outside of it (an editor, a
file tool) becomes a version of its own before the next write.

Capability `memory_versions`. All requests carry `agent_id` and `request_id`;
a failure answers `ok:false, error`.

| Request | Answer |
|---|---|
| `memory_versions {path?, before?, limit?}` | `memory_versions_result {versions, next?}` |
| `memory_version {id, path?}` | `memory_version_result {id, at, who, reason, changes}` |
| `memory_restore {scope: fact/topic/all, version, to: before/at, fact_id?, path?, dry_run?, force?}` | `memory_restore_result {ok, version?, changes, collisions, error?}` |

A version: `{id, at, who, reason, source_title, paths, added, changed, ended,
removed, restored_from?}`; `who` is `user|agent|import|upkeep|review|takeover|restore`.
A change: `{path, title, kind: added|changed|ended|removed, fact_id?, before?, after?}`.
A collision: `{path, title, fact_id?, then, now}`; `force: true` takes `then`.
`before` in `memory_versions` is the `next` of the last page.

## Names for dictation

`memory_names {limit?}` answers `memory_names_result {names: [text]}`, the most
used names first, in the right spelling. The app gives them to the
transcription as `prompt` for dictation in the chat of this Sidekick only
(Whisper: at most 224 tokens). No list or an old host: as before. The names are
never logged. Capability `memory_names`.

## History and names in the app

`lib/features/assistant/memory/`: `memory_history_*` (list, entry, words),
`memory_restore_flow.dart` (take back, collision, undo), `sidekick_names.dart`
(dictation). An old host has no history button and keeps `memory_edit undo`.

| The user taps | Frame |
|---|---|
| Take back on one fact | `scope: fact, to: before` with `fact_id` and `path` |
| Take back on a topic of the entry | `scope: topic, to: before` with `path` |
| Take all of this back | `scope: all, to: before`: only what this entry changed |
| Go back to this day | `scope: all, to: at` with the last entry of that day, first as `dry_run` |
| Undo in the notice | `scope: all, to: before` with the `version` of the answer |

- A step that changed something answers with `version`. `collisions` without
  `version` means: nothing changed, ask the user. `force` takes `then` for all.
- `source_title` is shown as it is ("Voice note"). `reason` is not shown;
  `start` marks the first entry, which nobody can take back.
- The names are in the memory of the app only: once per Sidekick and start, again
  after `memory_changed`. `dictationPrompt` cuts whole names below 224 tokens; its
  count is an upper bound, because the app has no tokenizer. When the service
  refuses a request with names, one more goes out without them.
- Live dictation: the socket gets `config.prompt`. Only a server that answers
  `{"status": "ready", "prompt": true}` transcribes there. With an
  older server, a dictation with names is uploaded at the stop.
