# QA: app integration (2026-12-23)

How it was checked: `npm run test:e2e` (real server on a random port, two and
more browser contexts) writes screenshots of every flow step to
`_scratch/office/integration/shots/`; they were looked at after each of three
full runs, then fixed and run again. Unit tests: `npm test`.

## Found and fixed

| # | Where | What was wrong | Fix |
|---|---|---|---|
| 1 | Docs | Bullet and number markers missing (Tailwind preflight resets `list-style`) | `index.css` gives the editor content its markers back |
| 2 | AI | The scripted test model was created again for every request, so the agent repeated its first tool call 12 times | one provider per script (`integration/ai.tsx`) |
| 3 | Offline | With the network gone the socket stayed open and the status said "Gespeichert" | `offline`/`online` events disconnect/reconnect (now also inside @office/sync) |
| 4 | Presence | A closed tab stayed as an avatar (and as a coloured cell frame in Sheets) for 30 s; the same person in two tabs showed twice | awareness cleared on `pagehide`; one avatar per person id |
| 5 | Avatars | Own entries showed the initials "DU" | initials from the real name everywhere ("Du" stays as label) |
| 6 | History | "Wiederherstellen" was disabled when the chosen version was the newest one, although the document had changed since | always enabled for editors |
| 7 | History | The first version "Dokument erstellt" of a template was never written (created before the socket was up); the list stayed empty until reopening | written after the first sync; list reloads after (re)connecting and when the pane opens |
| 8 | Ribbon | Font select empty, or "$heading" / "Geist Variable" | font names normalised (`adapter.ts` `fontName`) |
| 9 | Ribbon | Disabled buttons had no tooltip (disabled buttons get no pointer events), so "Folgt" was invisible | "soft" disabled state: `aria-disabled`, faded, tooltip "…: Folgt" |
| 10 | Adapter | The packages return a new state object per `getState()`; used directly in `useSyncExternalStore` that re-renders forever | cached, mapped snapshot per change (`wrapApi`) |
| 11 | Open | A new document waited up to 15 s for a server copy that cannot exist yet | the creator's first open skips the wait |
| 12 | Phone, Docs | The A4 page was shrunk and cut off on the right | pageless reflow to the screen width, no ruler or comment column |
| 13 | Phone, Slides | The thumbnail rail took half the width; the slide was tiny | rail becomes a strip at the bottom, notes hidden |
| 14 | Sync errors | After "Alle Links widerrufen" English messages ("the document keys changed") popped up | German messages per error code; quiet for one's own rotation |
| 15 | Templates | Sheets showed "28.400,00 €" and cut bold totals | whole-euro format for whole numbers, wider columns, sum formulas |
| 16 | Build | Manual chunking made the start page preload all three editors (6 MB) | dynamic imports only: start page 1.0 MB (322 KB gzip), editors on demand |
| 17 | Share | Link roles, invites and expiry looked available but did nothing | edit/view/password links are real; invites, commenter role and expiry are visibly "Folgt" |
| 18 | Tests | The unit-test setup imported the sync adapter before `vi.mock` | store imported lazily in `src/test/setup.ts` |
| 19 | Slides | While a slide text box was in edit mode, every shell re-render took the focus back into the text box: a comment or AI prompt typed at that time went into the slide. Cause: `getState()` called Quill's `getFormat()` without a range, which focuses the editor | `packages/slides/src/editor/controller.ts` `getState` reads the format of the current or last saved range without focusing (package change, its 94 tests green) |

## Left (with place)

| # | Where | What | Note |
|---|---|---|---|
| 1 | Docs | With a side pane open the page sits left of centre (the package keeps room for its comment cards right of the page) | `packages/docs/src/editor/DocsEditor.tsx` (`SHEET_W`) |
| 2 | Sheets | Formula results (template sums) appear 0.1–1 s after opening (worker); an early screenshot shows empty sums | by design of the worker engine |
| 3 | Docs | "Tabelle" replaces selected text (TipTap insert) instead of inserting after it as Word does | `packages/docs/src/editor/commands.ts` (`table`) |
| 4 | History | "Aktuell" marks the newest saved version, not the live state | `src/components/shell/panes/HistoryPane.tsx:133` |
| 5 | Ribbon | 95 commands are "Folgt" (Docs 32, Sheets 43, Slides 20): page setup, design tab, formula category menus, Sheets zoom, slide animations beyond appear/fade | tables in `src/integration/{docs,sheets,slides}.tsx` |
| 6 | Share | Invite by account, commenter role, link expiry | need the account index (protocol 2 `AccountIndex`) and a server expiry |
| 7 | Title for link users | Now read from the encrypted meta record (`getDocMeta`) before opening; the Y.Doc `officeMeta` map stays as fallback for documents made before | `src/integration/sync.ts` (`fetchDocMeta`) |
