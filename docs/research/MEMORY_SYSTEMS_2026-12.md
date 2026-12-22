# Memory systems for a personal agent (2026-12-22)

Question: new information arrives. How does the system know that the fact
already stands in a file that is not in context?

Labels: **[P]** primary source (documentation, issue tracker, paper). **[V]**
claim of a vendor or author about their own system. **[3P]** third party.
*Inference* = our conclusion. Our own memory: `docs/agents/PERSONAL_MEMORY.md`.

## 1. Claude Duet

**Status.** Research preview from 2026-10-21 [[P]](https://claude.com/resources/articles/claude-duet).
General release on 2026-12-10 for Pro, Max, Ultra and Team, without a waitlist,
but not in the EEA, the UK or Switzerland [[P]](https://claude.com/changelog/claude-duet-out-of-research-preview).

**Function.** A proactive agent with one main thread, optional channels that share
one memory, and its own cloud computer. It accepts text and voice. It sends a
morning brief and checks apps every few hours
[[P]](https://support.claude.com/en/articles/17631495-get-started-with-claude-duet).

**Memory** [[P]](https://support.claude.com/en/articles/11817273-use-claude-s-chat-search-and-memory-to-build-on-previous-context):

- Duet reads and writes the account memory. Chat and cloud Cowork share it.
- Claude saves "individual topics" during the chat, not a summary after it.
- A background review links related notes and merges duplicates. It moves
  outdated lines under a **History** heading in the same note. This runs "from
  time to time" on Pro, Max and Ultra.
- Chat search is a separate path (RAG) with citations.
- The user can read, edit and delete each topic in Settings.
- Duet also keeps **working notes that Settings does not show**. The user can
  only delete them together with all Duet data.
- Deleted chats leave their memory entries behind.

**Import and export.** The user pastes a memory list that the other AI wrote.
The import is experimental and can omit personal details. The export is a .zip of Markdown files [[P]](https://support.claude.com/en/articles/12123587-import-and-export-your-memory-from-claude).
We found no import of full chat histories.

**Price.** No extra cost. Duet uses the plan limits. Background work counts
toward the weekly limit, not the five-hour limit [[P]](https://support.claude.com/en/articles/17631495-get-started-with-claude-duet).

**The MemoryLake article** [[3P]](https://www.memorylake.ai/blogs/claude-duet-memory)
(from a competitor) is out of date. It reports a US waitlist and
no search in project chats; the current help page has neither limit. It does not
mention the working notes or the background review.

## 2. Systems: write path and recall

### Mem0
- **Old write path:** extract facts, then compare them with stored memories
  (ADD, UPDATE, DELETE). Mem0 dropped this in April 2026: it was slow, and
  overwrites destroyed information [[V]](https://mem0.ai/blog/mem0-the-token-efficient-memory-algorithm).
- **New write path:** one call that only adds, then deduplication and entity links.
- **OSS:** `add()` returns only ADD. The graph is no longer in OSS [[P]](https://docs.mem0.ai/migration/oss-v2-to-v3).
- **Platform:** "Dream" marks contradicted facts as superseded and merges
  duplicates when memories are added. Nothing is deleted [[P]](https://docs.mem0.ai/platform/features/dream).
  *Inference:* reconciliation came back, but without destruction.
- **Recall:** semantic, BM25 and entity scores, fused.
- **Weakness:** at 10M tokens it reports 32.5 for contradictions and 16.3
  for temporal questions [[V]](https://mem0.ai/blog/mem0-the-token-efficient-memory-algorithm).

### Hindsight
- **Write path:** store raw facts first. A background job recalls related
  observations and then creates or refines them. Each observation keeps quotes
  and a proof count [[P]](https://hindsight.vectorize.io/developer/observations).
- **Dedupe:** at cosine 0.97 or higher, a model decides "merge" or "keep".
- **Contradiction:** the text is rewritten to include the change. Raw facts stay.
- **Recall:** semantic, keyword, graph, temporal [[P]](https://hindsight.ai/oss/developer/retrieval).
- **Weaknesses, user or maintainer reports:** 11 contradicted observations stayed valid after
  four corrections [[P]](https://github.com/hindsightai/hindsight/issues/7036).
  Restatements became new observations; about 80% had one source fact
  [[P]](https://github.com/hindsightai/hindsight/issues/7061). An update probably
  overwrote another topic and lost an email address [[P]](https://github.com/hindsightai/hindsight/issues/6228).

### Zep / Graphiti
- **Write path:** extract entities and facts. Find candidates with vector and
  full-text search. A model decides "duplicate" or not. Fact dedupe searches
  only between the same two entities [[P]](https://arxiv.org/html/2501.13956).
- **Contradiction:** the old fact gets an end date. Four timestamps separate
  "true in the world" from "known to the system".
- **Import:** units analyze in parallel, but commit in order. Each commit
  repairs only collisions [[P]](https://help.getzep.com/graphiti/core-concepts/concurrent-ingestion).
- **Provenance:** each fact keeps a set of source episodes [[V]](https://blog.getzep.com/how-zep-tracks-provenance-in-agent-memory).
- **Weakness:** an open report shows a wrong start date that expired the newer,
  correct fact [[P]](https://github.com/getzep/graphiti/issues/2357).

### Letta
- **Store:** Markdown in git. Root files are always in the prompt. Folders have
  a `MEMORY.md` index. There is no vector index by default [[P]](https://docs.letta.com/concepts/memfs).
- **Reconciliation:** the agent selects the file. "Dreaming" subagents
  consolidate, and `/doctor` finds duplicates [[P]](https://docs.letta.com/configuration/memory).
  We found no documented cross-file check at write time.
- **Filesystem test:** plain files plus search got 74.0% on LoCoMo, against
  68.5% that Mem0 reported for itself in 2025 [[V]](https://www.letta.com/blog/benchmarking-ai-agent-memory).

### Supermemory
- **Write path:** a "dreaming" phase links facts as *updates*, *extends* or
  *derives*. `isLatest` marks the current fact; history can remain
  [[P]](https://supermemory.ai/docs/concepts/graph-memory).
- **Weakness:** the hosted engine is closed, so its rules cannot be checked
  [[3P]](https://zby.github.io/commonplace/agent-memory-systems/reviews/supermemory.html).

### Anthropic API
- **Memory tool:** file commands only. Your application stores them
  [[P]](https://platform.claude.com/docs/en/agents-and-tools/tool-use/memory-tool).
- **Memory stores:** many small files, maximum 100 kB each and 10,000 per
  store. Each change makes an immutable version [[P]](https://platform.claude.com/docs/en/managed-agents/memory).
- **Dreams** (research preview): a job reads a store and 1 to 100 sessions, then
  writes a **new** store. Reason: agent writes are local, so stores
  collect duplicates and contradictions [[P]](https://platform.claude.com/docs/en/managed-agents/dreams).
  No source says that Duet uses this API.

### Hermes Agent
Two small files are always in the prompt. A full file returns an error, and the
agent must consolidate. Old chats need `session_search` [[P]](https://hermes-agent.nousresearch.com/docs/user-guide/features/memory).
*Inference:* all curated memory is in context, so the write-time problem does not
occur. This does not scale to topic documents.

## 3. Research on our central question

- **Finding the old fact is not sufficient.** In the STALE test, LightMem had
  the old fact in its top 3 candidates in 60.5% of cases. It marked only 3.3%
  of these old entries for update [[P]](https://arxiv.org/html/2605.06527v1).
- **A decision at write time helps.** On the same small model, the authors'
  prototype went from 8.7% to 68.0%. It marks old states as active, stale or
  unknown. It also checks *dependent* facts: a move changes the commute. It
  needs a fixed schema [[V]](https://arxiv.org/html/2605.06527v1).
- **A small candidate set can be enough.** MemLACE takes at most 15 candidates
  (semantic + same entity + linked neighbours) and reranks to 5. A model selects
  merge, update, contradict or no action. It beat Hindsight 51.9 to 50.3 on
  BEAM-100K with 66.6% less runtime [[V]](https://arxiv.org/html/2609.03201).
- **Keep the originals.** MemLACE lost 1.43 points when it merged texts.
- **Topic Markdown works for recall.** SoMem lets an agent maintain linked topic
  files with source references. Code rejects invalid edits. It got 88.96 on
  LoCoMo, against 80.32 for Mem0 in the same setup [[V]](https://arxiv.org/html/2611.11929).
- **Topic Markdown alone is weak for updates.** In the same paper, SoMem got
  77.56 on LongMemEval knowledge updates and Mem0 got 91.03. The LoCoMo run cost
  $229.73, against $6.75 for Mem0.

## 4. Benchmarks

| Benchmark | Measures | Known criticism |
|---|---|---|
| [LoCoMo](https://arxiv.org/abs/2402.17753) [P] | QA over up to 35 sessions | 6.4% wrong answer keys; judge accepted 63% of wrong answers [[3P, memory vendor]](https://penfieldlabs.substack.com/p/we-audited-locomo-64-of-the-answer) |
| [LongMemEval](https://arxiv.org/abs/2410.10813) [P] | Extraction, multi-session, temporal, updates, abstention; 500 questions | The S set (115K tokens) fits in one context window (same audit) |
| [LongMemEval-V2](https://arxiv.org/abs/2605.12493) [P] | Experience of **web agents**, up to 115M tokens | Not about a person's life |
| [BEAM](https://arxiv.org/abs/2510.27246) [P] | Ten abilities, up to 10M tokens | Synthetic chats; 51 defects reported [[V]](https://supermemory.ai/blog/beam-benchmark-bugs/) |
| [STALE](https://arxiv.org/abs/2605.06527) [P] | Changes that nobody states directly; 400 scenarios | Best model tested: 55.2% |
| [MemoryAgentBench](https://arxiv.org/abs/2507.05257) [P] | Includes selective forgetting | Tested older product versions |

**BEAM 10M, reported:** Supermemory 70.5 [[V]](https://supermemory.ai/research/runs/beam-10m.md),
Hindsight 64.1 [[V]](https://hindsight.vectorize.io/blog/2026/04/02/beam-sota),
Mem0 48.6 [[V]](https://mem0.ai/blog/mem0-the-token-efficient-memory-algorithm).
Do not rank these: models and prompts differ. Supermemory also tuned its
settings on the test questions (same page).

**LongMemEval, reported:** Mem0 94.4 (platform) [[V]](https://mem0.ai/blog/mem0-the-token-efficient-memory-algorithm),
Zep 71.2 with GPT-4o in 2025 [[V]](https://arxiv.org/html/2501.13956). In the
SoMem setup, Mem0 got 72.8 [[3P]](https://arxiv.org/html/2611.11929). The setup
changes the score by more than 20 points.

**Independent:** on MemoryAgentBench, Mem0 got 18% and Zep 7% on single-hop fact
consolidation, and 2% and 3% on multi-hop [[3P]](https://arxiv.org/html/2507.05257).
In another study, every reproduced memory system scored below the plain
long-context model [[3P]](https://arxiv.org/abs/2612.13756). It did not test Mem0, Zep or
Hindsight.

**Copy these categories:** knowledge update; contradiction without a clear
winner; implicit and dependent change; false premise in the question; temporal
and event order; multi-session; abstention; exact recall of user and assistant
statements; standing instructions. **Add our own:** restatement in other words
(file count must not grow), fact in an unopened file, two people with the same
name, corrected speech recognition errors, import run twice, import out of
order, fact moved between files, user edit against agent edit.

## 5. Memory interfaces

- **Claude:** a topic list with edit and delete [[P]](https://support.claude.com/en/articles/11817273-use-claude-s-chat-search-and-memory-to-build-on-previous-context).
- **ChatGPT:** a summary that the user can correct, plus "Sources" and "Why this
  memory?" below answers. OpenAI says that both can be incomplete [[P]](https://help.openai.com/en/articles/8590148-memory-faq).
- **Letta:** memory graph, file editor, git history and diffs [[P]](https://docs.letta.com/configuration/memory).
- **Disliked:** a hidden profile without control. One blogger preferred
  the old list with browse and delete [[3P]](https://simonwillison.net/2025/May/21/chatgpt-new-memory/).
- **Graphs:** an Obsidian user called the graph "a bunch of dots" without any
  action [[3P]](https://forum.obsidian.md/t/whats-the-point-of-the-graph-view-how-are-you-using-it/71316).
  Others defend it [[3P]](https://www.eleanorkonik.com/its-not-just-a-pretty-gimmick-in-defense-of-obsidians-graph-view).

Anecdotal; we found no user study.

## 6. Design recommendation (inference)

**The model must not know where a fact is. Code must look before each write.**

1. **Source.** Keep each voice note and chat unchanged, with its original time.
2. **Claims.** Extract small claims: person or thing, attribute, value, event
   time, source quote.
3. **Index.** Give each claim in every Markdown file a stable ID. Index all
   claims by entity and alias, attribute, full text and vector. The index can
   be rebuilt from the files. A user edit updates it.
4. **Lookup.** For each new claim, search the full index, not only the probable
   topic file. Add linked claims. Rerank to about five.
5. **Decision.** A model reads both texts and selects: same, adds detail,
   replaces, conflicts, or new. "Same" adds only a source. "Replaces" moves the
   old line to History with an end date. "Conflicts" keeps both and asks the
   user. Similarity alone never decides.
6. **Patch.** Code applies the change to the one file. It rejects a patch that
   loses other claims. Each change has a version and an undo.
7. **Move.** A move changes the path, not the ID.
8. **Nightly check.** Compare claims about the same entity again, and check
   dependent facts. Lookup can miss, so this step is mandatory.

**Recall:** a small core file, a topic index, hybrid search over claims, then
the original source when details matter.

**Import:** extract in parallel, commit oldest first, and use source IDs so that
a second run changes nothing.

**Dashboard:** topics first, then current facts, History, source and "changed
today". Show a graph only for one topic. Hide no notes.

**Measure separately:** was the old claim found, was the decision correct, was
the file correct, was the answer correct. Test the lookup first.
