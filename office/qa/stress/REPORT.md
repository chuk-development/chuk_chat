# Chuk Office: stress, chaos, fuzz and load report (2026-12-23)

Scope: `office/packages/sync` (protocol 3), `office/server`, the editor
models of `office/packages/{docs,sheets,slides}`, and the real app
(`office/app`, e2e build). Tests only; no package, server or app file was
changed. Code: `office/qa/stress` (see `README.md` there). Raw results:
`_scratch/office/qa/stress/results/*.json`, event logs
`_scratch/office/qa/stress/logs/` and `run/live-*.log`, UI artefacts
`_scratch/office/qa/stress/ui/`.

All runs were made against the code on disk between 16:30 and 21:30 on
2026-12-23, while another agent was changing `sync` and `server` (the server
and the provider changed under the runs: `hello_timeout`, pre-HELLO limits,
owner-signed rotation, strict link policy by default). Every run bundles the
server fresh from `office/server/src`, so each run tests the code of that
moment. `packages/sync/src` was last changed at 17:18, `server/src` at
17:51; the repros for F1, F2, F4 were re-run at 21:10 to 21:19 and 21:55
(all three still fail), F3 at 21:30 (2 of 10 lost).

## Environment (read this before the numbers)

The tests ran inside `app-t3code.slice`, which is capped at **3 CPUs for all
T3 agents together** (`cpu.max 300000 100000`, weight 20) and was throttled
the whole time (`nr_throttled` 2 064 180, `throttled_usec` 1.27e12). Host
load average 30 to 200, swap 41 of 42 GB in use. My processes got about 1 %
of a core each while the host showed 50 % idle (`vmstat`: 170 to 200
runnable tasks). Consequences:

- Wall-clock latencies are not usable as product numbers (see "Load and
  soak"). CPU-time numbers are (`test/client-cost.test.ts`).
- Several findings below appeared first because the clients were slow
  (requests that time out while the server commits). They are proven again
  with deterministic repros that do not depend on load.
- `npm test` takes 15 to 30 minutes here; on an idle machine the quick set
  is about 3 to 5 minutes.

## What ran

| Part | Runs | Size |
|---|---|---|
| Chaos, Node, real sync clients + real server process | slides ×3, sheets ×2, docs ×1 (seeds 1001, 2002, 3003), slides and sheets without rotation (1101, 2102) | 5 to 6 clients per run (owner, edit link with link record, commenter, edit members, one member removed in the middle), 25 s of random ops plus setup and heal, 130 to 350 ops per run, faults: partitions (held / reset), offline, client restart, server SIGTERM and SIGKILL restarts on the same port, compaction, version create and restore, member removal, key rotation |
| Targeted repros (from the chaos findings) | `rotate-ack-loss`, `late-ack` ×2, `busy-owner`, `commenter-faults` ×7 cases plus repeats | deterministic or about 1 in 3 |
| UI chaos, Playwright, system Chrome headless | docs, sheets, slides | 3 browser contexts per document, keyboard + ribbon clicks + menus + offline toggles |
| Protocol fuzz | 2 full runs (seed 4242), 10 phases each | 1000 random frames, 2400 mutated frames, 130 ordering/fragment frames, replays, oversized frames, 32 × 1 MiB unfinished fragments, 200 slow-loris TCP + 100 silent WS sockets, 800 sockets on one document, 600 fuzzed HTTP requests on 26 endpoints |
| Load / soak | quick 10 docs × 3 clients × 30 s; soak 50 docs × 5 clients × 15 min; CPU cost 1 doc × 5 clients × 1000 updates | 250 clients in 5 worker processes |

## Results in short

| Check | Result |
|---|---|
| Server crashes (chaos, fuzz, soak, UI) | **0** (no unexpected exit in any run, also under SIGKILL restarts and all fuzz phases) |
| Server memory | flat: 66 to 75 MB RSS in every run (soak 66 → 74.8 peak → 74.5 MB end; fuzz peak 119 MB during 32 MiB of unfinished fragments, back to 81 MB) |
| Server CPU | about 1 ms CPU per stored entry including fan-out to 4 peers (flat from 200 to 1000 entries of history) |
| Client CPU | 1.1 to 1.6 ms CPU per delivered update (decrypt, signature, chain, store), flat from 200 to 1000 entries |
| Convergence, runs without a rotation failure | slides 1001 (first run, 173 ops, 9 faults incl. SIGKILL restart): converged in 0.3 s, ledger complete, late joiner equal. Sheets 2102: all honest clients equal (digest identical); only the removed member differs (expected) |
| Convergence, other runs | failed, each time explained by one of the bugs below (rotation lockout, false `gap` halt, dropped commenter entries) or by clients that could not connect on the throttled machine (`hello_timeout` / `handshake_timeout` loops) |
| Lost acknowledged edits | none found in converged runs; acked commenter comments are lost by bug F3 |
| Removed member's later edits | never in the document (`victimLeaked` 0 in all runs); the server also closes the removed member's socket (`access_revoked`) |
| Integrity alarms for honest behaviour | **yes**: one false `gap` violation that halted the owner (F2); `role` warnings that drop honest commenter comments (F3) |
| UI chaos | docs, sheets, slides: 3 contexts equal at the end in all three, 0 page errors, 0 app console errors (only Chrome's own `ERR_INTERNET_DISCONNECTED` lines during the planned offline periods) |
| Fuzz | 0 crashes, 0 hangs, /health always answered, canary document always delivered (85 ms to 6.8 s, load-bound), every HTTP answer 2xx/4xx or 501 (accounts off) |


## Chaos runs (seed, outcome, cause)

Replay: `STRESS_SEED=<seed> STRESS_VERBOSE=1 npx vitest run test/<file>`
(the seed fixes the op and fault plan; timing on a loaded machine still
varies). Event log per run: `_scratch/office/qa/stress/logs/chaos-<label>.log`.

| Label (file) | Seed | Ops | Faults | Outcome | Cause |
|---|---|---|---|---|---|
| slides-1001 (chaos-slides), run 1 | 1001 | 173 | pause 2, cut 3, offline 2, SIGKILL restart 1, member removal 1 | pass: converged in 0.3 s, ledger complete (0 missing), late joiner equal, server 0 crashes, 71 MB (the removal came at the very end, so no later edits to check) | (rotation planned but not reached in that run) |
| slides-1001, run 2 | 1001 | 194 | as above + rotation | fail | F1: rotation committed, `rotate()` no answer, all clients `rotated` / `not_found` |
| sheets-2002 (chaos-sheets) | 2002 | 62 | compaction, removal, rotation | fail | F1 (same), F4 (`members.remove()` > 20 s) |
| docs-3003 (chaos-docs) | 3003 | 346 | versions 2, offline, client restart, pause 3, cut, removal, rotation | fail | F2 (owner halted: `gap: expected seq 164, got 165`), F4, rotation `timeout`, F3 (role drops) |
| sheets-norotate-2102 | 2102 | 162 | pause, SIGKILL restart, removal | honest clients equal (identical digest); counted as fail only because `members.remove()` hung (F4), so the harness still treated the removed member as honest | F4 |
| slides-norotate-1101 | 1101 | 334 | pause 7, offline, cut, SIGKILL restart, removal | fail | F3 (28 to 30 commenter entries dropped per client), F5 (two clients stuck in `connecting`), F4 |

Invariants that held in every run: no server crash or unexpected exit
(6 SIGKILL / SIGTERM restarts in total), server RSS 66 to 75 MB, no edit of
the removed member after its removal in any document (`victimLeaked` 0; the
server also closed the removed member's socket with `access_revoked`), late
joiners that could open the document loaded snapshot + chain with no
violation.

## Findings

Severity: Critical = data loss for everyone or permanent lockout; High =
data loss for some or a false integrity halt; Medium = liveness or wrong
result under realistic conditions; Low / Info.

### F1 Critical: a key rotation whose answer is lost locks everybody out of the document

Component: `office/packages/sync/src/provider.ts` `rotate()` (client) with
`office/server/src/server.ts` ROTATE handling (protocol: no recovery path).

The new doc key, sign key and read token exist only inside the running
`rotate()` call. The server commits the rotation, sends ACK, then closes
every socket with 4010. If the rotating client does not process that ACK
(connection drops at that moment, tab killed, or the request timer of 30 s
fires first on a slow device), `rotate()` rejects (`offline` /
`timeout`) and the new keys are gone. The old keys get `not_found`. No
client, not even the owner, can open the document again; the content on
the server is encrypted with a key nobody has.

Repro (deterministic): `npx vitest run test/rotate-ack-loss.test.ts`
(ws client that drops all input right after it sent ROTATE). Result:
`rotate()` rejected `offline connection closed`; reopening with the
owner's keys gives `not_found, not_found`, text empty. Seen in the chaos
runs too: sheets 2002 and slides 1001 (rotation committed on the server,
`rotate()` gave no answer within 30 s, all clients `not_found` /
`rotated`), docs 3003 (`rotate()` rejected `timeout` after 154 s on the
throttled machine).

Fix direction: persist the pending rotation (new keys) in the local store
before sending ROTATE; on any failure, probe the server with the new read
token (or make ROTATE idempotent and resend it) and return the keys if the
epoch exists; never drop generated keys after the request left the client.

### F2 High: an ACK that arrives after the request timeout makes the writer halt with a false `gap` violation

Component: `office/packages/sync/src/provider.ts` (`request()` timeout and
the ACK path that records the own entry in the chain).

When a write request (member list change here; the same path holds for
other requests whose entry is recorded on ACK) times out on the client but
the server stored the entry, the late ACK is ignored. The client never
records its own log entry; the next broadcast entry is `seq + 1`, the chain
check reports `gap: expected seq N, got N+1`, and with `integrity: 'halt'`
the provider stops syncing. The user sees a tamper alarm for honest
behaviour, and the API said `timeout` although the change is in the log.

Repro (deterministic): `npx vitest run test/late-ack.test.ts -t "live socket"`
(request timeout lowered to 100 ms, proxy delay 150 ms per direction).
Result: `members.add` rejected `timeout`, integrity `violation:gap: expected
seq 2, got 3`, halted. Seen in the docs chaos run 3003: after
`members.remove()` and `rotate()` both timed out on the throttled client,
the owner halted with `gap: expected seq 164, got 165`. A stalled link
(TCP pause 33 s) does not trigger it: the client reconnects and resyncs
(first case in the same file passes).

Fix direction: on a request timeout, keep the request id and accept a late
ACK (record the entry), or treat a missing own seq as "fetch the headers
for that range" instead of a violation; a timed-out write should be
reported as "unknown", not as "failed".

### F3 High: a commenter's comments are dropped by every client (silent loss; the commenter sees them as saved)

Component: `office/packages/sync/src/provider.ts` `filterComments()` /
`office/packages/sync/src/roots.ts` `checkRoots()` (receiver side), possibly
the commenter's resend path.

Scenario: a commenter goes offline, writes comments, comes back while the
owner keeps typing. In about one of three runs, all other clients drop the
commenter's next entry with `role: entry N: a commenter changed content we
do not have; dropped`, and every later comment of that commenter (same Yjs
client id, missing clock) is dropped too. The commenter's `pendingCount` is
0 and it shows all its comments; the owner and a fresh late joiner show only
the ones before. A second variant loses the last comments without any
integrity event. The dropped entry applies cleanly to the owner's final
state (no missing struct, no missing delete range: diagnosis in the test),
so the check ran against an incomplete scratch copy, not against a bad
update.

Repro: `COMMENTER_FAULTS=ownerEditsWhileCommenterOffline,ownerEditsWhileCommenterOffline,ownerEditsWhileCommenterOffline npx vitest run test/commenter-faults.test.ts`
(fails about 1 in 3: 5 of 12 tries between 18:40 and 19:30, 2 of 10 in the
final re-run at 21:30; examples: written 15, at owner 3 / 4 / 5 / 13 / 14,
at commenter 15, late joiner equal to the owner). Seen in chaos slides 1101
(28 to 30 `role` warnings per client) and docs 3003. Other faults
(commenter offline without concurrent owner edits, partition, commenter
restart, server SIGTERM / SIGKILL) passed.

### F4 Medium: removing a member (and rotating) waits until the owner stops typing

Component: `office/packages/sync/src/provider.ts` `sendRoster()`,
`rotate()`, `claimOwnership()`, `rekey()`: all `await this.whenSynced()`,
which needs "nothing pending".

An owner who keeps typing on a link with 100 ms round trip never reaches
"nothing pending", so `members.remove()` does not return; meanwhile the
member that is being removed can still write. Repro (deterministic):
`npx vitest run test/busy-owner.test.ts` (a key every 40 ms, RTT 100 ms):
`members.remove()` still pending after 20 s, it finished 0.8 s after the
typing stopped. In the chaos runs `members.remove()` did not finish within
60 s three times. Fix direction: wait for "connected and synced up to now"
(chain position), not for an empty pending queue; a roster entry does not
depend on unsent text.

### F5 Medium: slow clients are cut off by the new HELLO timeout and loop

Component: `office/server/src/server.ts` (`HELLO_TIMEOUT_MS` 10 s, pre-HELLO
limits) with the provider's `handshakeTimeout`.

On the throttled machine honest clients got `hello_timeout` (server closes
1008) and `handshake_timeout` (client) repeatedly; in slides 1101 two
clients ended in `connecting` with 99 and 97 pending changes after the
90 s heal window. A slow phone or a tab in the background can hit the same
loop. Each reconnect also re-sends history, which adds load. Also:
`MAX_PRE_HELLO_PER_IP` 16 refused 688 of 800 parallel sockets with HTTP
429 (fuzz `many-connections`); many people behind one NAT reconnecting after
a server restart can hit that. Fix direction: count the HELLO timeout from
the last byte received, not from the upgrade; exponential backoff with
jitter on `handshake_timeout`; document the per-IP limit for offices behind
one address.

### F6 Low: `fetch failed / other side closed` on POST /v1/docs in a loop

Component: `office/packages/sync/src/http.ts` `call()` (no retry) with the
server's default keep-alive (Node 5 s). The first soak attempt failed after
some of 50 sequential `createDocument()` calls with `UND_ERR_SOCKET other
side closed` (keep-alive race). The registration is idempotent; `call()`
could retry once on a network error for idempotent requests. The harness
now retries (`httpRetries` in the result).

### F7 Low: client compaction fails under load (`snapshot_failed`)

`snapshot_failed` errors on owner and link editors in docs 3003, sheets
2002 and the soak (7). No data loss seen; compaction is retried later.
Component: provider `compact()`; probably the 30 s request timeout on a
slow client (same class as F2). Not analysed further.

### F8 Info: fuzz details

- Random bytes, mutated frames, varint bombs, huge length prefixes, type
  swaps, spliced messages, text frames: answered with `bad_message`,
  `not_ready`, `bad_signature`, `chain_mismatch`, `conflict`, `not_found`,
  close 1003 (text) or 1008; no `internal` error, no crash.
- Replays: the same signed update again (same socket and new socket) →
  `duplicate`; on another document → `chain_mismatch`; with another base →
  `bad_message`. Nothing accepted twice.
- Oversized: 70 KiB awareness and 80 KiB metadata → `too_large`; a 9 MiB
  frame → close 1009.
- Unfinished fragments without HELLO (SEC-06): first run (before the
  security fix landed) +42 MB RSS for 4 sockets × 40 MiB; second run
  (with `hello_timeout` and the pre-HELLO byte limit) +3 MB, sockets closed.
  Fixed.
- Slow-loris: 200 TCP sockets sending an upgrade request byte by byte stay
  open (Node `headersTimeout` 60 s) without affecting other documents
  (canary 85 ms). Info only.
- HTTP: 600 fuzzed requests (bad JSON, deep nesting, 2 MB strings,
  `__proto__`, wrong types, bad base64, bad tokens): 200/204/400/403/404/413,
  501 for account endpoints (accounts off). No 500.

### F9 Info: harness notes (not product bugs)

- With the default link policy now `strict`, an edit link needs a link
  record; the harness creates links with `links.create`.
- The chaos runs report a rotation failure as a failure and then cannot
  check convergence (no keys); the runs without rotation exist for that.

## Load and soak

CPU cost (CPU time, so valid on the throttled machine;
`results/client-cost.json`):

| History (entries) | Client CPU per delivered update | Server CPU per stored entry |
|---|---|---|
| 200 | 1.52 ms | 1.10 ms |
| 400 | 1.12 ms | 1.05 ms |
| 600 | 1.61 ms | 1.25 ms |
| 800 | 1.56 ms | 1.15 ms |
| 1000 | 1.59 ms | 0.90 ms |

So one core serves about 900 entries/s with fan-out to 4, and one client
core handles about 650 incoming updates/s. No growth with history.

Soak 50 documents × 5 clients × 15 min (`results/soak-50x5-15m.json`):
29 081 writes, server RSS 66.3 → 74.8 (peak) → 74.5 MB, server CPU about
0 to 1 % of a core the whole time, SQLite (with WAL) 1.2 → 5.7 MB, 0
crashes, 0 integrity events, 0 rate limits. **Delivery latency is not
meaningful**: the 5 client processes got about 1 % CPU each (cgroup
throttling), so they delivered only 12 084 of 116 324 expected updates
(p50 333 s, p95 766 s) and 50 of 50 documents were still not equal 145 s
after the last write. The server was idle, so the backlog was in the
clients. Quick load (10 × 3 × 30 s): p50 5.3 s, p95 16.6 s, same cause.
Re-run `npm run soak` on an idle machine for real latency numbers.

Compaction: in the chaos runs (`compactEvery` 60) clients made snapshots
and late joiners loaded them (late joiner equal in 4 of 6 runs; the other
two were rotation lockouts). In the soak the clients did not reach
`compactEvery` 200 (throttled). SQLite growth per stored entry about 200 to
300 bytes plus the encrypted body.

## UI chaos

Real app, e2e build of 21:05 (`_scratch/office/qa/stress/app-e2e`), served
by `vite preview`, own server process, 3 Chrome contexts (Anna creates and
shares an edit link through the share dialog; Jonas and Lena open it).
Random keyboard input, shortcuts (undo, redo, bold, select all + delete),
ribbon buttons with their menus (file, export, print, present, share, AI and
similar commands skipped), tab switches, clicks into the editor, and offline
periods of 2 to 7 s (`context.setOffline`). Then all three views
(`api.ai.readView()`) must be equal.

| Editor | Seed | Actions (3 people) | Converged | Page errors | App console errors | Chrome network lines while offline |
|---|---|---|---|---|---|---|
| Docs | 5009 | 14 | yes | 0 | 0 | 0 |
| Sheets | 5011 | 54 | yes (3574 chars each) | 0 | 0 | 16 |
| Slides | 5011 | 26 | yes | 0 | 0 | 0 |

Few actions: each browser got about 1 % CPU (see Environment); the long
run (`STRESS_LONG=1`, 180 s per editor) did not fit into this session.
Views, action lists and screenshots: `_scratch/office/qa/stress/ui/`.

One unconfirmed observation: in the first UI run (18:15, heavy throttling)
the joining contexts stayed at "Verbinde …" with an empty document region
for 60 s in all three editors. Not seen again in three later runs; the
later runs also waited for the editor element with `toBeAttached` instead
of `toBeVisible` (the Slides editor element was attached and working but
not "visible" for Playwright, screenshot `ui/slides-join-failed.png`).

## How to re-run

```bash
cd office/qa/stress
npm test                                   # repros (F1, F2, F4, F3), fuzz-lite, load-lite, chaos slides
npm run test:chaos                         # chaos for all three editors + the two runs without rotation
npm run test:ui                            # UI chaos (builds the app in e2e mode)
npm run soak                               # long versions of everything
STRESS_SEED=1001 STRESS_VERBOSE=1 npx vitest run test/chaos-slides.test.ts   # replay a seed with a live log
```
