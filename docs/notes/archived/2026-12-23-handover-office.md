# Handover: Chuk Office, state at the end of 2026-12-23

Plane epic CHAT-407. Build plan and contracts: `office/ARCHITECTURE.md`.
The usage limit ended the session; this is the state when it stopped.

## What exists

- `office/packages/{crypto,sync}`, `office/server`: E2E sync, protocol 4
  (signed hash chain, member keys and roles, offline-first creation, link
  records, account index and invites, encrypted blobs and metadata, the
  security fixes SEC-01..23 on the server side).
- `office/packages/{docs,sheets,slides}`: real editors, all ribbon commands,
  import/export, AI toolsets, import hardening (zip/XML/image limits, HTML
  and SVG sanitising, one URL check).
- `office/packages/ai`: providers, agent loop, change review, AI pane.
- `office/app`: the product shell (home, ribbon, panes, share, history,
  six themes, bridge to the Flutter host).
- Flutter: `lib/features/office/` (WebView host, loopback bundle server,
  bridge, "Dokumente", "In Office öffnen" in chat, Office tools in the chat
  behind `kFeatureOffice`). See `docs/OFFICE.md`.
- QA projects: `office/qa/formats` (`MATRIX.md`), `office/qa/stress`
  (`REPORT.md`), `office/qa/parity` (`PARITY.md`).

## Not verified, do first

1. The app e2e suite (`office/app`, `OFFICE_E2E_SLOW=3 npx playwright test
   --workers=1`) was never green against protocol 4. The wiring agent saw
   Docs not reach "synced" with the working-tree sync; check if this is the
   strict link default or a real break. All runs of the day ran at load
   average 40-190 (seven agents at once), so many failures are timeouts.
2. Sync bugs with repro tests: CHAT-432 (F1 lost rotation answer locks
   everyone out, F2 false gap alarm, F3 commenter comments dropped, F4
   remove/rotate hang, F5 HELLO timeout loop).
3. Office tools in the chat were never seen working end to end in a real
   headless run (`lib/features/office/debug/office_chat_debug_main.dart`).
4. Rebuild the Flutter bundle (`scripts/build_office_bundle.sh`) from the
   newest tree before any test in the app.
5. Re-run `npm test` in `office/qa/formats` (LibreOffice comparison never
   ran) and `office/qa/parity` and `npm run soak` in `office/qa/stress` on an
   idle machine.

## Open decisions for the owner

- DNS record `office.chuk.chat` -> dps (Cloudflare) for the sync server and
  the on-demand WASM modules (CHAT-422).
- `'unsafe-eval'` in the host CSP stays until the Typst compiler runs without
  it (`office/INTEGRATION_REQUESTS.md` item 10.3).

## Top bugs from the QA reports

- Formats: openpyxl xlsx with notes does not open; txt encoding ignored; one
  broken image aborts Docs PDF; internal links and hanging indents grow on
  each docx round trip; odt/ods/HTML-with-CSS import loses a lot; odp is
  advertised but not supported.
- Parity: Strg+K/Strg+H/Strg+Enter in Docs, colour buttons without palette,
  Tab/Enter in Sheets, sort includes the header row, Strg+Z after "Alle
  übernehmen", no inline AI menu, no service worker for offline reload.
