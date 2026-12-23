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
| 5 | Ribbon | (done in round 4) | see "Round 4" below |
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
| 10 | Print, Sheets | (done in round 4: the package's print pages) | |
| 11 | Editors | Strings inside the packages (their toolbars, cards, dialogs) are German only | packages' own i18n |
| 12 | Unit tests | Docs text extraction cannot run under Vitest (y-tiptap loads its own yjs copy); covered by the e2e compare test | `src/integration/round3.test.ts` |

## Round 4 (2026-12-23): editor features wired, app bugs

Checked with `npm test` (unit), the new specs `e2e/r4-commands.spec.ts`
(former "Folgt" buttons per app, clicked in the real ribbon with their
dialogs, effect checked in the document; comments of Sheets and Slides for
two people through the package model; `comments.migrate`),
`e2e/r4-idle.spec.ts` (render counters, title search race),
`e2e/r4-layout.spec.ts` (phone in a mobile viewport, tablet, 1280 px) and
`e2e/r4-shots.spec.ts` (every ribbon tab and the package dialogs, light and
dark, with a token check), plus all older specs. Screenshots:
`_scratch/office/wiring/` (`shots/`, `e2e/`, `layout/`), looked at in three
rounds.

### Found and fixed

| # | Where | What was wrong | Fix |
|---|---|---|---|
| 38 | Ribbon | 95 commands were "Folgt" although the packages have them now | adapters pass the app ids through (`pass`), ask for values with the shell's choice / text / form dialogs (`Ask.tsx`: `current` mark, `askForm`), new state keys for pressed buttons; ribbon buttons with a fixed value that should ask (margins, size, columns, theme, page colour, slide size, durations, animation start) lost the fixed value |
| 39 | Title search | The result rows disappeared right after they opened ("element was detached from the DOM", `r3-commands`). Cause: not a render loop but a stale timer: picking a result blurred the field, the blur set a 120 ms close timer, and the next search typed inside those 120 ms was closed by it (often under load) | the timer is cancelled on focus, typing and pick (`CommandSearch.tsx`); `e2e/r4-idle.spec.ts` types the next search at once, three times |
| 40 | Shell renders | Every package notification (awareness tick, caret move, remote change) gave a new state object, so the title bar, ribbon, status bar and open search results rendered again each time; `useT()`/`useTr()` gave a new function per render, so every callback built on them (`reason`, `enabled`, `why`, palette rows) changed each render | `wrapApi` keeps the snapshot when the mapped state and the status are equal (`sameState`), i18n hooks are memoised per language, the editor gets stable `user`, `blobs`, `searchDocuments`; dev-only render counter, idle test with two people: 0 renders |
| 41 | Phone, Docs | In a mobile viewport (WebView) the page was 942 px wide in 390 px, text cut on the right: the package sets the zoom box width inline since round 2, the phone CSS had no `!important` there | `index.css` phone rules win over the inline width/height |
| 42 | Tablet, Docs | The A4 page touched the right edge at 820 px | zoom to the width on tablets (`EditorPage.tsx`) |
| 43 | Title bar, 1280 px | Long titles were cut (E2E label and save text took the room); the title sat above the centre line (`items-baseline`) | below 1360 px the two labels become icons (tooltip and screen reader text stay), title centred |
| 44 | Phone start page | Template descriptions were cut after a few words | two lines (`line-clamp-2`) |
| 45 | Docs package | A failed Typst / pandoc load stayed cached: every later PDF/odt export failed until reload | `pdf.ts`, `odt.ts` forget a rejected promise (`test/moduleRetry.test.ts`) |
| 46 | Sheets | A failed IronCalc load stayed cached in the app | `loadEngine()` forgets a failure; "Erneut versuchen" button |
| 47 | Bridge | `setContacts` was never accepted (not in the protocol list); there was no way to hand the account secret over | `setContacts` and `setAccount` in `protocol.ts` (validated), handlers in `App.tsx`; `setConfig` goes to `window.__officeConfig.apply` (`integration/config.ts`: `setSyncConfig`, module base) |
| 48 | Bridge | Any window could post commands (a page that opened Chuk Office could set the sync URL and so receive the access token) | `message` events only from the own window or, in an iframe, the parent |
| 49 | Comments | Commenter links opened read only, no comments (`canComment` was "writer") | `mode: 'comment'` for the comment role: Docs `comment`, Sheets comment-only (`suggest`), Slides new `commentOnly` (package change, `test/commentOnly.test.ts`) |
| 50 | Rename | A late meta record (e.g. the registration of a document made offline) could undo a rename just done | own rename wins for 15 s in both title observers |
| 51 | Package dialogs | Slides checkboxes in the system grey, dialog titles bold 700 | app CSS: `accent-color: var(--primary)`, titles 600 |

### Left (with place)

| # | Where | What | Note |
|---|---|---|---|
| 13 | Docs | "Ebene nach vorne", "Gruppieren" disabled with reason | `@office/docs` has no overlapping objects (README of the package) |
| 14 | Sheets | "Rechtschreibung" disabled with reason | no German dictionary in `@office/sheets` |
| 15 | Comments | Two writers opening an old document at the same moment both run `comments.migrate`; a thread keeps its id, replies may appear twice | `packages/sheets` `migrateShellComments`, `packages/slides` `importShellComments` |
| 16 | Sheets dialogs | Native `<select>` elements (tokens, but no shadcn select) | `packages/sheets/src/ui/Dialogs.tsx` |
| 17 | e2e | On a machine under heavy load (load average 40 to 70 during this round) single steps need far longer than usual; the preview build may take minutes (`webServer.timeout` raised to 15 min) | `playwright.config.ts` |
