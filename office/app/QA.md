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
| 5 | Ribbon | 95 commands are "Folgt" (Docs 32, Sheets 43, Slides 20): page setup, design tab, formula category menus, Sheets zoom, slide animations beyond appear/fade | tables in `src/integration/{docs,sheets,slides}.tsx` |
| 6 | Share | Invite by account works only when the host configured the account (`configureAccount`) and the contact carries a Chuk account id; member role changes after an invite stay local | `src/components/shell/ShareDialog.tsx`, sync functions in `office/INTEGRATION_REQUESTS.md` item 8 |
| 7 | Title for link users | Now read from the encrypted meta record (`getDocMeta`) before opening; the Y.Doc `officeMeta` map stays as fallback for documents made before | `src/integration/sync.ts` (`fetchDocMeta`) |

## Round 3 (2026-12-23): product features and polish

WCAG check of 108 screens (6 themes x 9 screens x 2 sizes, 3822 texts):
no text under AA; lowest ratios light 4.8, dark 5.8, graphit 6.6, nachtblau
5.7, sepia 4.7, "Hoher Kontrast" 7.4 (AAA). Details: `_scratch/office/app/round3/contrast.json`.

Checked with `npm test` (unit), the new specs `e2e/r3-*.spec.ts` (share,
comments and bell for all three apps, history and compare for all three
apps, home, command search, print, English UI, all themes with a WCAG check,
performance) plus the 27 older specs, against the real server. Screenshots in
`_scratch/office/app/round3/` (`flows/`, `themes/` for every theme at 1440x900
and 390x844), looked at after each of three runs and fixed.

### Found and fixed

| # | Where | What was wrong | Fix |
|---|---|---|---|
| 20 | History | "Aktuell" marked the newest saved version, not the live state (old item 4) | an entry "Aktuelle Version" for the live state on top; saved versions never say "Aktuell" |
| 21 | Phone, backstage "Neu" | Template captions ran past their fixed-width cards into the next card | the wrapping gallery is a grid whose cards share the width, thumbnails scale to the card; e2e measures every caption inside its card |
| 22 | Home | Owner showed "DU" / the guest after the host app set the person (`setUser`) | documents of a local guest of this browser go to the signed-in person; own documents follow name and colour; the avatar uses the current profile |
| 23 | Title bar | The search results lay under the ribbon (stacking order) | the centred search has its own layer |
| 24 | Sidebar | Navigation rows were squeezed to 22 px | rows keep 32 px |
| 25 | Command search | English words missed commands whose ribbon label is shorter than the command name ("Kommentar" vs "Neuer Kommentar") | both names, both languages are searched |
| 26 | Share | After new keys (revoke) the dialog closed itself (the editor remounts) | it opens again after the remount |
| 27 | Bell | A share notification written before the person's list was loaded got lost | the list loads at start and when the host sets another person |
| 28 | Share | The same person from two contact sources appeared twice when one copy was excluded | every key of a skipped contact counts as seen |
| 29 | History | After "Vergleichen" the list stayed in pick mode (no version menu) | pick mode ends when the comparison starts |
| 30 | Compare, Sheets | Float noise (0.17300000000000001) and id markers in formulas (⟦C1,R1⟧) | numbers rounded to 12 digits, formula ids decoded to A1 |
| 31 | Share | A password link showed as "…#Passwort-" (cut) | own display "… · Passwort-Link" |
| 32 | Ribbon i18n | "KI-\nAssistent" became "KIAssistent" | a hyphen before a capital stays |
| 33 | e2e | Two runs at once failed (Vite preview lock) | `--bypass-lock` on the preview |
| 34 | Unit tests | Same-millisecond order made a store test flaky | checks membership |
| 35 | Compare | "1 Wörter neu", "1 Zellen geändert" | singular forms |
| 36 | Share | The sync agent's protocol 3 link records landed during the round | links are made with `createShareLink` (role incl. comment, server expiry, password) and revoked alone with `revokeShareLink`; the old rotation path stays for links without a record; collab spec accepts the longer link fragment |
| 37 | Themes | Light: muted text #71717a on muted surfaces 4.4:1 (tabs, keys, selected rows); dark themes: red text 4.1:1 | light muted-foreground #6b6b74 (4.8:1); red text #f87171 in dark themes (buttons keep their red); a token test checks muted text on muted and accent surfaces |

### Left (with place)

| # | Where | What | Note |
|---|---|---|---|
| 8 | Bell | Notifications are local: a mention reaches the person when they open the document | content-free push needs the server (feature research 4.2) |
| 9 | Compare, Docs | Plain text per block (no heading or bold styles); tables as tab-separated rows | `src/integration/diff.ts` (`extractDocsText`) |
| 10 | Print, Sheets | Print area = used range of the active sheet (CSV values, no cell styles) | needs `page.printArea` / a PDF export in `@office/sheets` |
| 11 | Editors | Strings inside the packages (their toolbars, cards, dialogs) are German only | packages' own i18n |
| 12 | Unit tests | Docs text extraction cannot run under Vitest (y-tiptap loads its own yjs copy); covered by the e2e compare test | `src/integration/round3.test.ts` |
