# office/qa/stress

Chaos collaboration, protocol fuzzing, load and soak tests for Chuk Office.
Tests only: nothing in `office/packages`, `office/server` or `office/app` is
changed. Every run bundles the server fresh from `office/server/src`
(esbuild, into `_scratch/office/qa/stress/build/`) and starts it as its own
Node process on a random free port with its own data folder, so a run always
tests the newest code and can kill and restart the server.

Results, logs and data: `_scratch/office/qa/stress/` (`results/*.json`,
`logs/chaos-*.log` = event log of a chaos run, `run/live-*.log` with
`STRESS_VERBOSE=1`, `data/<run>/server.log`, `ui/` = UI views, actions,
screenshots). Findings: `REPORT.md`.

## Commands

```bash
npm install
npm test                      # quick: repros (rotation ACK loss, late ACK, busy owner, commenter), fuzz-lite, load 10x3 for 30 s, chaos slides 25 s
npm run test:chaos            # chaos for all three editors (with rotation and member removal) + slides/sheets without rotation
npm run test:all              # every vitest file (adds the CPU-cost benchmark)
npm run test:ui               # UI chaos, 3 browser contexts per editor, 40 s each (builds the app in e2e mode first)
STRESS_UI_NOBUILD=1 npm run test:ui   # reuse the last build in _scratch/office/qa/stress/app-e2e
npm run soak                  # long: chaos 5 min per editor (8-10 clients), fuzz x5 + 3000 sockets, load 50x5 for 15 min, UI 180 s per editor
npx vitest run test/chaos-sheets.test.ts       # one file
STRESS_SEED=1234 npx vitest run test/chaos-docs.test.ts   # replay a seed (SEED_DOCS, SEED_SHEETS, SEED_SLIDES, SEED_FUZZ, SEED_UI also work)
STRESS_VERBOSE=1 ...          # live event log in _scratch/office/qa/stress/run/live-<label>.log
```

Timing: on an idle machine `npm test` takes about 3 minutes. On the shared
dev PC (load average 30 to 200, swap full) it takes 15 to 30 minutes; the
numbers in `REPORT.md` say which.

## What runs

- `src/chaos.ts`: one document, N clients (`@office/sync` `openDocument`,
  `ws` sockets, each behind its own TCP proxy `src/proxy.ts`), the real
  editor models (`src/apps.ts`: Docs = TipTap + Docs extensions + command
  runner in happy-dom, Sheets = Workbook + IronCalc + SheetOps, Slides =
  SlidesModel). Roles: owner, edit link (link record), commenter (comment
  link), edit members, one member that the owner removes. Random ops, random
  faults from the seed: partition (held bytes / reset), offline, client
  restart, server SIGTERM / SIGKILL restart, compaction, version create and
  restore, member removal, key rotation. Invariants: convergence (model view
  and `stateDigest`), no lost acknowledged edit (append-only map `qaLedger`,
  one key per op, ack = the provider no longer has that pending update), no
  edit of the removed member after its removal, no integrity violation, no
  server crash, bounded RSS, a fresh late joiner sees the same content.
- Repros of the findings in `REPORT.md`: `test/rotate-ack-loss.test.ts` (F1), `test/late-ack.test.ts` (F2), `test/commenter-faults.test.ts` (F3), `test/busy-owner.test.ts` (F4). They fail until the bug is fixed.
- `test/client-cost.test.ts`: CPU time per update on client and server (valid on a throttled machine).
- `src/fuzz.ts`: random bytes, mutated valid frames, wrong field values,
  ordering and fragment games, replays, oversized frames, unfinished
  fragments (memory), slow-loris (TCP and WebSocket), many connections,
  fuzzed JSON on all HTTP endpoints. A canary document must keep working.
- `src/load.ts` + `src/loadWorker.ts`: D documents x C clients in W worker
  processes; delivery latency, server RSS / CPU, SQLite size, snapshots.
- `ui/ui-chaos.spec.ts`: Playwright, system Chrome headless, three contexts
  editing one document per editor with keyboard and ribbon clicks and short
  offline periods; compares the documents and fails on any page or console
  error.

All test clients come from 127.0.0.1, so the per-IP limits are raised
(`MANY_CLIENTS_ENV` in `src/server.ts`), except in the fuzzer, which keeps
the default byte, frame, HELLO and connection-time limits.

## Dependencies

| Package | License | Use |
|---|---|---|
| `vitest` | MIT | Test runner |
| `@playwright/test` | Apache-2.0 | UI chaos (system Chrome) |
| `ws` | MIT | WebSocket client in Node |
| `esbuild` | MIT | Bundles the server and the load worker |
| `happy-dom` | MIT | DOM for the Docs editor in Node |
| `@types/node`, `@types/ws` | MIT | Types |
