# Optimization audit, 2026-12-10

Read-only audit. No code was changed and nothing was benchmarked. Each finding
was checked against the code at the given line. The gains are estimates. Measure
before and after each fix.

Scope: the Flutter client (`lib/`), the Agents host (`agents/`) and the API
server (`api_server/`, a separate repository at `/home/user/git/api_server`).

Not listed again (done today): CHAT-226, CHAT-227, CHAT-228, CHAT-229,
CHAT-236, CHAT-237, CHAT-238. Known and open: CHAT-232, CHAT-234, CHAT-235.

## Ranking

Ranked by user-felt gain per effort. Gain: big / medium / small. Effort: S (hours),
M (a day or two), L (more). Risk: low / med / high.

| # | Area | Title | Where | What the user feels | Gain | Effort | Risk |
|---:|---|---|---|---|---|---|---|
| 1 | client UI | Mic level redraws the whole chat screen | `lib/features/chat/screens/chat_ui_desktop.dart:1857` | Jank and heat while he records a voice message | big | S | low |
| 2 | client UI | Each streaming save rebuilds sidebar, tray menu and phone root | `lib/features/chat/storage/chat_storage_crud.dart:1345` | Dropped frames during every streamed answer | medium-big | S | low |
| 3 | server | `done` frame waits for the billing insert | `api_server/routers/ai/multiplex.py:4014` | 60–90 ms extra at the end of every pass, more in tool turns | medium-big | S | med |
| 4 | client UI | Desktop sidebar search scans every message per keystroke | `lib/features/chat/sidebar/sidebar_desktop.dart:126` | Typing in the search field lags with many chats | big | S | low |
| 5 | client data | Delete chat waits for one storage call per image, in series | `lib/features/chat/storage/chat_storage_crud.dart:1846` | A chat with images stays in the list for seconds after "Delete" | medium | S | low |
| 6 | server | Agents relay posts every host frame to the peer replica and waits | `api_server/routers/cowork/cowork_relay.py:579` | Agents streaming stutters; stalls during a deploy | big | M | med |
| 7 | agents | New TCP and TLS connection for every model call | `agents/runtime/src/chuk_agents_runtime/backend.py:803` | Slower first token and slower browser steps | big | M | med |
| 8 | server | Crawl batch runs its rate-limit checks one after another | `api_server/routers/ai/crawl.py:520` | Multi-URL crawl starts 0.1–0.4 s late | medium | S | low |
| 9 | client data | Model catalogue: fetched twice, decoded on the UI isolate, no cache first in the selector | `lib/features/model_selection/screens/model_selector_page.dart:450` | Spinner on the model page; 267 KB download more than needed | medium | S | low |
| 10 | agents | One sealed relay frame per model chunk | `agents/executor/src/chuk_agents_executor/executor.py:6857` | Less smooth Agents stream on a weak network; phone battery | medium | S | low |
| 11 | agents | Subagents have no token or time cap | `agents/runtime/src/chuk_agents_runtime/subagents.py:110` | A wedged fan-out can burn credits unseen | medium (money) | S | low |
| 12 | client UI | Small thumbnails decode the full picture | `lib/features/agents/thread/agents_attachment_chips.dart:238` | Memory spikes and scroll jank in image-heavy chats | medium | S | low |
| 13 | server | HTTP endpoints build a Supabase client on the event loop | `api_server/routers/ai/images.py:686` | Short stalls in every stream on the replica | medium | S | low |
| 14 | server | Credit check makes two serial round trips | `api_server/services/payment_service.py:394` | Image, transcribe, embeddings start 55–110 ms late | medium | S | low |
| 15 | server | `/v1/user/status` calls Stripe on every request for some users | `api_server/routers/billing/user.py:167` | Slow credit display; Stripe rate-limit risk | medium | S | low |
| 16 | client data | Chat sync pulls the id list of all chats every 30 s | `lib/features/chat/storage/chat_sync_service.dart:281` | Mobile data and battery while the app is open | medium | M | low |
| 17 | client data | Media manager shows a spinner and lists everything on each open | `lib/features/media/screens/media_manager_page.dart:78` | Media page is slow to show anything | medium | M | low |
| 18 | client data | First open of each chat fetches and decrypts all artifact content | `lib/features/artifacts/services/artifact_storage_service.dart:361` | Extra round trip and UI-isolate work per chat open | medium | M | low |
| 19 | server | Image and tool-result cache lives in one replica only | `api_server/services/tool_result_cache.py:179` | Multi-MB re-upload after a reconnect on the phone | medium | M | med |
| 20 | server | Embeddings and images create a new httpx client per request | `api_server/routers/ai/embeddings.py:162` | 50–150 ms TLS handshake per embeddings call | medium | S | low |
| 21 | agents | Two background memory model calls after every user turn | `agents/runtime/src/chuk_agents_runtime/runtime.py:1264` | Cost per turn, also for "ok" | medium (money) | S | low |
| 22 | client data | Workspace files are encrypted on the UI isolate | `lib/features/workspaces/services/workspace_storage_service.dart:1595` | Frozen UI while a large file uploads or opens | medium | S | low |
| 23 | client data | `savedChats` sorts every chat on every read | `lib/features/chat/storage/chat_storage_state.dart:211` | Small cost on every sidebar and phone-root rebuild | small | S | low |
| 24 | client data | Each Agents relay socket pings every 5 s when idle | `lib/features/agents/relay/agents_cloud_relay.dart:286` | Radio never sleeps while the Agents half is open | small-medium | S | low |
| 25 | client UI | Room thread builds every turn at once | `lib/features/agents/rooms/room_thread_view.dart:170` | Slow open of a long room | small-medium | S | low |
| 26 | server | Crawl fetch has no size cap and strips HTML on the loop | `api_server/routers/ai/crawl.py:177` | Stream stutter while someone crawls a heavy page | medium (tail) | S | low |
| 27 | server | Audio length check writes a temp file on the loop | `api_server/routers/ai/transcribe.py:114` | Stream stalls during long voice uploads | small-medium | S | low |
| 28 | agents | MCP managers per session are never closed for idle | `agents/executor/src/chuk_agents_executor/executor.py:8223` | Host RAM and thread count grow over weeks | medium (RAM) | S | low |
| 29 | agents | Each model step re-reads and re-measures the full history | `agents/runtime/src/chuk_agents_runtime/loop.py:1068` | Pause between steps in old, long Agents chats | small-medium | M | med |
| 30 | server | Generated-image store has a time limit only | `api_server/routers/ai/images.py:117` | Nothing, until a burst causes an OOM restart | small (risk) | S | low |
| 31 | agents | 100 ms wait loops in the executor | `agents/executor/src/chuk_agents_executor/executor.py:1599` | Idle CPU wake-ups on the 24/7 PC | small | S | low |
| 32 | client data | Offline queue decrypts every row on each change | `lib/features/chat/offline/offline_queue_service_native.dart:467` | Small UI-isolate cost while messages wait offline | small | S | low |
| 33 | client data | "Used in chats" decrypts full chat payloads one by one | `lib/features/media/services/image_storage_service.dart:493` | Slow image details in the media manager | small | S | low |
| 34 | client data | Notes tool keeps all notes in SharedPreferences | `lib/features/tools/handlers/notes_tools.dart:836` | Slower cold start as notes grow | small | S | low |

## Client UI

### 1. Mic level redraws the whole chat screen

- **Now:** `AudioRecordingHandler._computeAmplitudeFromPcm` calls
  `onLevelsChanged` for every PCM chunk
  (`lib/features/chat/composer/audio_recording_handler.dart:649`).
  The chat screen answers with `setState(() {})` on its whole state
  (`lib/features/chat/screens/chat_ui_desktop.dart:1857`,
  `lib/features/chat/screens/chat_ui_mobile.dart:2128`). On Linux a second
  timer does the same every 30 ms (`lib/features/chat/screens/chat_ui_desktop.dart:1865`).
- **Why it is waste:** the screen state is the full chat: transcript, composer,
  menus. Only the level bars change.
- **Fix:** put the levels in a `ValueNotifier<List<double>>`. Wrap only the
  visualizer in a `ValueListenableBuilder`. Remove the screen `setState` and the
  30 ms timer. Throttle the notifier to one change per frame.
- **Measure:** profile build, record 10 s, count UI-thread build ms per frame
  before and after (DevTools timeline or `scripts/perf_bench.sh --census`).

### 2. Each streaming save rebuilds sidebar, tray menu and phone root

- **Now:** during a stream the desktop saves the chat every 2 s
  (`lib/features/chat/screens/desktop_send_logic.dart:1935`). The phone saves
  through a 700 ms debounce
  (`lib/features/chat/controllers/chat_persistence_handler.dart:26`).
  Each save that has new text calls `ChatStorageState.notifyChanges(id)`
  (`lib/features/chat/storage/chat_storage_crud.dart:1345`). Every listener then does full
  work:
  - the sidebar copies and sorts all chats and calls `setState`
    (`lib/features/chat/sidebar/sidebar_common.dart:175`,
    `lib/features/chat/sidebar/sidebar_desktop.dart:88`);
  - the tray rebuilds its native menu after 400 ms
    (`lib/app/desktop/system_tray_service_io.dart:282`);
  - the phone root in swipe mode calls `setState` on the whole wrapper
    (`lib/app/shell/root_wrapper_mobile.dart:312`);
  - the window title recomputes (`lib/app/desktop/window_title_service.dart:54`).
- **Why it is waste:** during a stream only the message text changes. The
  order, the title and the star of the chat stay the same after the first
  save.
- **Fix:** give the change event a kind (list-relevant or content-only), or let
  each listener compare a small key (order of ids, titles, stars) and return
  early when it is the same. Content-only events skip the sidebar, the tray and
  the phone root.
- **Measure:** count sidebar and root builds during one 60 s streamed answer
  (debug counter), and the build ms of frames that follow a save.

### 4. Desktop sidebar search scans every message per keystroke

- **Now:** `_onDesktopSearchChanged` runs `_filterDesktopChats` inside
  `setState` on every keystroke, with no debounce
  (`lib/features/chat/sidebar/sidebar_desktop.dart:126`). The filter lower-cases the
  text of every message of every loaded chat on the UI isolate
  (`lib/features/chat/sidebar/sidebar_desktop.dart:160`).
- **Why it is waste:** with hundreds of loaded chats this is megabytes of
  string work per key. The phone sidebar already debounces and filters in an
  isolate (`lib/features/chat/sidebar/sidebar_mobile.dart:194`).
- **Fix:** use the phone path on desktop too: debounce about 150 ms, filter in
  an isolate, drop stale results by generation. A concrete input for CHAT-234.
- **Measure:** type a 6-letter word in a 500-chat account; worst build frame
  per keystroke.

### 12. Small thumbnails decode the full picture

- **Now:** these sites decode at full resolution, with no `cacheWidth`:
  - 40x40 chip: `lib/features/agents/thread/agents_attachment_chips.dart:238`;
  - 32x32 workspace avatar: `lib/features/workspaces/widgets/workspace_panel.dart:153`;
  - 96x96 card thumbnail: `lib/features/chat/messages/bubble/cards.dart:902`;
  - markdown and web images in answers:
    `lib/features/chat/messages/markdown/markdown_message.dart:2712`,
    `lib/features/chat/messages/bubble/rich_blocks.dart:444`;
  - product card images: `lib/features/chat/messages/answer_blocks/visual_answer_blocks.dart:2081`.
- **Why it is waste:** a 4000x3000 photo costs about 48 MB of decoded memory
  for a 40 px chip. Other sites already pass `cacheWidth`
  (`lib/features/media/widgets/encrypted_image_widget.dart:264`).
- **Fix:** pass `cacheWidth` = shown width x device pixel ratio. For answer
  images use the layout width. Keep the full image for the viewer only.
- **Measure:** DevTools memory, image cache size after scrolling a chat with
  10 pictures.

### 25. Room thread builds every turn at once

- **Now:** `RoomThreadView` puts every turn into a plain `ListView(children:)`
  (`lib/features/agents/rooms/room_thread_view.dart:142`, `lib/features/agents/rooms/room_thread_view.dart:170`).
- **Why it is waste:** every turn of a long room is built and laid out on open
  and on each rebuild. The one-to-one thread already uses a lazy, anchored list.
- **Fix:** `ListView.builder` with the same rows, or the anchored transcript.
- **Measure:** open a room with 200 turns; build ms of the first frame.

## Client data

### 5. Delete chat waits for one storage call per image, in series

- **Now:** `deleteChat` first reads `image_paths`, then awaits
  `deleteEncryptedImage` once per image in a loop, and only then deletes the
  row (`lib/features/chat/storage/chat_storage_crud.dart:1809`,
  `lib/features/chat/storage/chat_storage_crud.dart:1846`). The sidebar awaits all of it
  before the chat leaves the list (`lib/features/chat/sidebar/sidebar_common.dart:366`).
- **Why it is waste:** Supabase Storage `remove` takes a list. N images cost N
  round trips, and the user waits for all of them.
- **Fix:** remove the chat from the list at once (optimistic, undo on error).
  Delete the row first, then all images in one `remove([...])` call in the
  background.
- **Measure:** time from "Delete" to the row leaving the list, for a chat with
  10 images.

### 9. Model catalogue: fetched twice, decoded on the UI isolate, no cache first in the selector

- **Now:**
  - The dropdown fetches `/v1/models_info` 5–8 s after start, even when the
    cache is fresh (`lib/features/model_selection/widgets/model_selection_dropdown.dart:458`).
    `ModelPrefetchService` already decides freshness
    (`lib/features/model_selection/services/model_prefetch_service.dart:58`).
  - The model selector page shows a spinner and fetches with no timeout and no
    cached list first (`lib/features/model_selection/screens/model_selector_page.dart:450`).
  - All three paths run `json.decode` on about 267 KB on the UI isolate
    (`lib/features/model_selection/screens/model_selector_page.dart:455`,
    `lib/features/model_selection/widgets/model_selection_dropdown.dart:804`,
    `lib/features/model_selection/services/model_prefetch_service.dart:105`).
- **Fix:** one fetch path (`ModelPrefetchService`), honour the 10 min cache in
  the dropdown, show the cached catalogue first in the selector and refresh
  behind it, add a timeout, decode with `compute`. Server side: see the
  `/v1/models_info` ETag note in finding 9b below.
- **9b (server):** `/v1/models_info` is re-encoded and re-gzipped on every
  request, with no ETag (`api_server/main.py:1803`,
  `api_server/chat/model_selection.py:51`). The `pricing_listed` field (about
  15 % of the payload) is not read by the app. Build the bytes once per
  refresh, serve an ETag (304), drop the unused field.
- **Measure:** bytes and requests to `/v1/models_info` per cold start; time to
  first row on the model page.

### 16. Chat sync pulls the id list of all chats every 30 s

- **Now:** every 30 s (`lib/features/chat/storage/chat_sync_service.dart:55`) the sync reads
  `id, updated_at` of all chats of the user
  (`lib/features/chat/storage/chat_sync_service.dart:281`).
- **Why it is waste:** with 1000 chats that is about 70 KB per tick, about
  8 MB per hour in front, on mobile data, for usually zero changes.
- **Fix:** ask only for rows with `updated_at` newer than the last seen value.
  Find deletions with a cheap count (head request) and read the full id list
  only when the count does not match, or every few minutes. Realtime is a
  further option.
- **Measure:** bytes per sync tick (`DiagnosticsLogService` `sync_cycle` event
  plus a byte count).

### 17. Media manager shows a spinner and lists everything on each open

- **Now:** each open calls `listUserImages` and `listAllUserArtifacts`
  (`lib/features/media/screens/media_manager_page.dart:78`). The image list walks all storage
  pages in series before it returns
  (`lib/features/media/services/image_storage_service.dart:424`). The artifact list reads every
  artifact row with `select()` and decrypts all content serially on the UI
  isolate (`lib/features/artifacts/services/artifact_storage_service.dart:316`,
  `lib/features/artifacts/services/artifact_storage_service.dart:2168`).
- **Why it is waste:** the page shows nothing until the slowest part ends. The
  grid needs names and dates only; artifact bodies are not shown in the grid.
- **Fix:** keep the last list in the kv cache and show it at once. Render each
  storage page as it arrives. Select artifact metadata only and decrypt a body
  when it opens.
- **Measure:** time to first tile on open, account with 300 images.

### 18. First open of each chat fetches and decrypts all artifact content

- **Now:** on the first open per session, `loadArtifactsForChat` runs
  `select()` for the chat (all columns, all content) and decrypts every body in
  a loop on the UI isolate (`lib/features/artifacts/services/artifact_storage_service.dart:354`,
  `lib/features/artifacts/services/artifact_storage_service.dart:361`,
  `lib/features/artifacts/services/artifact_storage_service.dart:2171`). The cache is in memory
  only.
- **Why it is waste:** most chats have no artifacts, yet every open pays a round
  trip. Chats with artifacts decrypt bodies nobody looks at yet.
- **Fix:** persist the per-chat artifact list (metadata) in the kv cache.
  Select metadata only; decrypt the body when the panel opens. Decrypt large
  bodies with `compute`.
- **Measure:** network calls per chat switch; UI-isolate ms in
  `_documentsFromRows`.

### 22. Workspace files are encrypted on the UI isolate

- **Now:** upload and download run `EncryptionService.encrypt` and `decrypt` on
  the whole file text (`lib/features/workspaces/services/workspace_storage_service.dart:1595`,
  `lib/features/workspaces/services/workspace_storage_service.dart:1855`,
  `lib/features/workspaces/services/workspace_storage_service.dart:1900`,
  `lib/features/workspaces/services/workspace_storage_service.dart:1941`). The cipher is pure Dart
  (`lib/core/encryption/encryption_service.dart:471`).
- **Fix:** use `encryptInBackground` / `decryptInBackground`, which already
  exist (`lib/core/encryption/encryption_service.dart:1008`).
- **Measure:** worst frame while a 2 MB text file uploads.

### 23. `savedChats` sorts every chat on every read

- **Now:** the getter filters, sorts and copies all chats on each call
  (`lib/features/chat/storage/chat_storage_state.dart:211`). Hot callers:
  `lib/features/chat/sidebar/sidebar_common.dart:204` (each sidebar
  `didUpdateWidget`), `lib/app/shell/root_wrapper_mobile.dart:852`
  (each phone-root build), `lib/app/shell/root_wrapper_mobile.dart:631`
  (a linear search where `getChatById` would do).
- **Fix:** memoize the sorted list; drop it in `notifyChanges`.
- **Measure:** CPU samples of `savedChats` in a profile during a stream.

### 24. Each Agents relay socket pings every 5 s when idle

- **Now:** the liveness tick runs every 500 ms and sends a ping after 5 s of
  quiet on an idle socket (`lib/features/agents/relay/agents_cloud_relay.dart:284`,
  `lib/features/agents/relay/agents_cloud_relay.dart:286`,
  `lib/features/agents/relay/agents_cloud_relay.dart:575`). `AgentsHostLinks` holds
  one controller per paired computer
  (`lib/features/agents/pairing/agents_host_links.dart:104`).
- **Why it is waste:** a frame every 5 s keeps the phone radio in its high
  power state. Two computers double it.
- **Fix:** raise `idleQuiet` to 20–30 s when no run is open and the app is not
  in front; keep the fast ping only after a send. Check the cost on the phone
  first.
- **Measure:** Android battery historian, 30 min idle with the Agents half
  open.

### 32. Offline queue decrypts every row on each change

- **Now:** each queue change calls `_emit`, which calls `listAll` and opens
  every row with `OutboxCipher.open` in series
  (`lib/features/chat/offline/offline_queue_service_native.dart:467`,
  `lib/features/chat/offline/offline_queue_service_native.dart:193`).
- **Fix:** keep decrypted rows in memory by id and `seq`; open only new or
  changed rows.
- **Measure:** UI-isolate ms per state change with 20 queued rows.

### 33. "Used in chats" decrypts full chat payloads one by one

- **Now:** to name the chats that use an image, the code decrypts each chat's
  full payload with plain `decrypt` and `jsonDecode` in a loop
  (`lib/features/media/services/image_storage_service.dart:493`,
  `lib/features/media/services/image_storage_service.dart:503`).
- **Fix:** take the title from `ChatStorageState.chatsById` (already in
  memory), or decrypt `encrypted_title` only.
- **Measure:** time to show the image details sheet.

### 34. Notes tool keeps all notes in SharedPreferences

- **Now:** the notes map is written as one JSON string to SharedPreferences
  (`lib/features/tools/handlers/notes_tools.dart:836`). `CLAUDE.md` says large data must
  not go there: the store loads in full at start.
- **Fix:** move notes to the kv table of the SQLite cache.
- **Measure:** size of the prefs file; `SharedPreferences.getInstance` time.

## Server (api_server)

Paths are in the `api_server` repository. The ms values use the ~55 ms
Supabase round trip measured in `api_server/docs/CHAT_HOT_PATH.md`.

### 3. `done` frame waits for the billing insert

- **Now:** after the last token, `_finalize` awaits `_bill_usage_once()` (the
  `usage_logs` insert) before it sends the `tps`, `timing` and `done` frames
  (`api_server/routers/ai/multiplex.py:4014`,
  `api_server/services/payment_service.py:609`). The app closes the stream on
  `done` (`lib/core/network/multiplex_connection.dart:838` (the `done` case)).
- **Fix:** send `done` first and finish billing in the shielded task that
  already exists. `mark_billed` already runs before billing, so a re-send stays
  safe. Check the order carefully: this touches money.
- **Measure:** `billing_ms` in the `timing` frame; gap from last token to
  `done` in the app.

### 6. Agents relay posts every host frame to the peer replica and waits

- **Now:** for every frame from the host, the receive loop awaits an HTTP POST
  to each peer replica, also when no controller of the user is there
  (`api_server/routers/cowork/cowork_ws.py:797`,
  `api_server/routers/cowork/cowork_relay.py:579`,
  `api_server/routers/cowork/cowork_peers.py:917`). The peer timeout is 5 s
  (`api_server/routers/cowork/cowork_peers.py:199`).
- **Fix:** keep a per-user "remote controllers present" flag that replicas push
  on controller connect and disconnect; skip the POST when it is false. Or
  deliver locally first and send the fan-out without waiting.
- **Measure:** fan-out calls per minute and their share with `count=0`; event
  loop lag (`api_server/services/loop_lag_monitor.py`).

### 8. Crawl batch runs its rate-limit checks one after another

- **Now:** a batch of N URLs awaits `enforce_rate_limit` N times in a loop,
  one Supabase RPC each, before any fetch starts
  (`api_server/routers/ai/crawl.py:520`).
- **Fix:** `asyncio.gather` the checks, or one RPC with a count argument.
- **Measure:** crawl `latency_ms` split by batch size.

### 13. HTTP endpoints build a Supabase client on the event loop

- **Now:** image, embeddings, transcribe, voice and billing endpoints use the
  sync `user.client` property (`api_server/main.py:147`), which runs
  `create_client` on the loop (about 35 ms CPU) with a cold TLS connection.
  Sites: `api_server/routers/ai/images.py:686`,
  `api_server/routers/ai/embeddings.py:216`,
  `api_server/routers/ai/transcribe.py:297`,
  `api_server/routers/ai/openai_audio.py:131`,
  `api_server/routers/ai/voice_token.py:189`,
  `api_server/routers/ai/voice_usage.py:203`,
  `api_server/routers/billing/user.py:142`.
- **Fix:** step one, `await user.aclient()`. Step two, one shared PostgREST
  connection pool with a per-request `Authorization` header.
- **Measure:** loop lag monitor; p50 of these endpoints.

### 14. Credit check makes two serial round trips

- **Now:** `user_billing` select, then a balance read, one after the other
  (`api_server/services/payment_service.py:394`,
  `api_server/services/payment_service.py:420`). The callers also run the rate
  limit first, in series. `/v1/user/status` repeats the pattern
  (`api_server/routers/billing/user.py:144`).
- **Fix:** gather the independent reads; overlap the rate limit.
- **Measure:** p50 of image, transcribe and status endpoints.

### 15. `/v1/user/status` calls Stripe on every request for some users

- **Now:** a churned customer, or a subscriber at 0 credits, triggers
  `sync_user_subscription` on every call: a DB read, `stripe.Subscription.list`
  and a DB write (`api_server/routers/billing/user.py:167`,
  `api_server/routers/billing/user.py:215`,
  `api_server/services/payment_service.py:1116`). Nothing is cached.
- **Fix:** cache the "nothing to repair" result per user for 10–15 min;
  webhooks stay the source of truth.
- **Measure:** `Subscription.list` calls per day in the Stripe dashboard.

### 19. Image and tool-result cache lives in one replica only

- **Now:** the cache is process memory
  (`api_server/services/tool_result_cache.py:179`); lookups at
  `api_server/routers/ai/multiplex.py:1472` and
  `api_server/routers/ai/multiplex.py:1713`. With two replicas about half of the
  lookups after a reconnect miss, and the app uploads the images again.
- **Fix:** on a local miss, ask the peer replica over the existing mesh before
  the answer is `cache_miss`.
- **Measure:** `cache_miss` frames per replica.

### 20. Embeddings and images create a new httpx client per request

- **Now:** `api_server/routers/ai/embeddings.py:162` (DeepInfra, first in the
  default chain), `api_server/routers/ai/images.py:186`,
  `api_server/routers/ai/images.py:484`.
- **Fix:** shared module-level clients, as Brave and the crawler already have.
- **Measure:** `/v1/embeddings` p50.

### 26. Crawl fetch has no size cap and strips HTML on the loop

- **Now:** `client.get` loads the whole body
  (`api_server/routers/ai/crawl.py:177`); three regex passes and `unescape` run
  synchronously (`api_server/security_utils.py:66`).
- **Fix:** stream with a byte cap (for example 5 MB); run extraction in
  `asyncio.to_thread`.
- **Measure:** loop-lag spikes that line up with crawl requests.

### 27. Audio length check writes a temp file on the loop

- **Now:** `detect_audio_duration` writes the upload (up to 100 MB) to a temp
  file and runs mutagen, synchronously
  (`api_server/routers/ai/transcribe.py:114`, called at
  `api_server/routers/ai/transcribe.py:305` and
  `api_server/routers/ai/openai_audio.py:183`).
- **Fix:** `asyncio.to_thread`, and parse from `BytesIO`.
- **Measure:** loop lag during transcribe requests.

### 30. Generated-image store has a time limit only

- **Now:** `_vault_put` keeps images up to 25 MB each for 900 s, with no total
  byte or count cap (`api_server/routers/ai/images.py:88`,
  `api_server/routers/ai/images.py:117`).
- **Fix:** a total byte cap with LRU eviction, as `ToolResultCache` has.
- **Measure:** process RSS and vault size.

## Agents host

### 7. New TCP and TLS connection for every model call

- **Now:** `BackendModelClient.complete()` makes a new event loop and a new
  async HTTP client for each call, then closes both
  (`agents/runtime/src/chuk_agents_runtime/backend.py:803`). This covers
  compaction, memory extraction, intent check, goal judge, interim writer and
  each browser fallback step. The main loop also builds a client per run
  (`agents/runtime/src/chuk_agents_runtime/pai/wiring.py:97`,
  `agents/runtime/src/chuk_agents_runtime/loop.py:1389`).
- **Fix:** one long-lived loop thread per executor with a shared, keep-alive
  client; `complete()` hands its work there with `run_coroutine_threadsafe`.
- **Measure:** `model_call total_ms` in the trace; count new connections
  (`ss -tn`) during a 30-step browser task.

### 10. One sealed relay frame per model chunk

- **Now:** each text or reasoning chunk goes through the secret scrubber,
  seal, base64, JSON, WebSocket and relay on its own
  (`agents/executor/src/chuk_agents_executor/executor.py:6857`,
  `agents/executor/src/chuk_agents_executor/executor.py:9141`,
  `agents/executor/src/chuk_agents_executor/executor.py:9091`).
- **Why it is waste:** 50–100 frames per second per run, each decrypted on the
  phone. The scrubber also cannot see a secret split over two chunks.
- **Fix:** buffer per run; flush every 50–100 ms or at about 512 characters,
  and at once before a tool call, a terminal event or a heartbeat.
- **Measure:** frames per second and bytes per run on the relay; host CPU.

### 11. Subagents have no token or time cap

- **Now:** `DEFAULT_MAX_CHILD_TOKENS = None` and `DEFAULT_CHILD_TIMEOUT_S = None`
  (`agents/runtime/src/chuk_agents_runtime/subagents.py:110`,
  `agents/runtime/src/chuk_agents_runtime/subagents.py:137`). The executor
  takes `subagent_limits` only when a caller passes it
  (`agents/executor/src/chuk_agents_executor/executor.py:1693`); no caller in
  host or manager does. The code comment says the executor should set a real
  value.
- **Fix:** set `SubagentLimits` in the host, for example 300k tokens and
  15 min per child.
- **Measure:** max `tokens_spent` per child in the `subagents` table.

### 21. Two background memory model calls after every user turn

- **Now:** after each run the Mem0 extraction (model call plus embeddings) and
  the personal-notes extraction (another model call) both run
  (`agents/runtime/src/chuk_agents_runtime/runtime.py:1264`,
  `agents/runtime/src/chuk_agents_runtime/memory.py:719`,
  `agents/runtime/src/chuk_agents_runtime/personal_memory.py:826`). The bar is
  12 characters (`agents/runtime/src/chuk_agents_runtime/personal_memory.py:83`).
- **Fix:** one extraction call for both, or a cheap pre-check (length, a fact
  hint, skip pure confirmations and steering turns).
- **Measure:** aux usage lines per run; number of stored facts before and after.

### 28. MCP managers per session are never closed for idle

- **Now:** each session that ever used connectors or the browser keeps its MCP
  manager, its threads and maybe a `docker exec` or Node process until the
  connector list changes or the executor stops
  (`agents/executor/src/chuk_agents_executor/executor.py:8223`).
- **Fix:** record last use per session; a reaper closes managers after 30 min
  idle. The tool list is cached, so a rebuild is cheap.
- **Measure:** host threads and RSS after 24 h; log the manager count.

### 29. Each model step re-reads and re-measures the full history

- **Now:** before each step `_ladder_input` loads the whole session from SQLite
  with `json.loads` per row and re-runs the tier-1 token estimate over every
  tool row (`agents/runtime/src/chuk_agents_runtime/loop.py:1068`,
  `agents/runtime/src/chuk_agents_runtime/state.py:858`,
  `agents/runtime/src/chuk_agents_runtime/context.py:1441`).
  `observe_user_turn` reads the whole conversation for the last user line
  (`agents/runtime/src/chuk_agents_runtime/runtime.py:1276`).
- **Fix:** cache per-row estimates by message id; load only rows after the
  summary cut; give `observe_user_turn` the last rows only. The prefix digest
  must stay the same (prompt cache).
- **Measure:** trace events `history_loaded` and `prepare` in ms against row
  count. Measure first: the size of this cost is not known.

### 31. 100 ms wait loops in the executor

- **Now:** `poll_interval = 0.1`
  (`agents/executor/src/chuk_agents_executor/executor.py:1599`), a queue get
  with a 0.1 s timeout (`agents/executor/src/chuk_agents_executor/executor.py:2176`),
  and approval waits of 0.1 s for up to 600 s
  (`agents/executor/src/chuk_agents_executor/executor.py:6655`).
- **Fix:** a sentinel in the queue or a shared event for stop and kill, then a
  blocking wait or a 1–5 s timeout.
- **Measure:** idle context switches of the host (`pidstat -w`).

## Checked and fine

These looked suspect and are not findings:

- Streaming text in the transcript is scoped to the last row through a
  `ValueListenableBuilder` (`lib/features/chat/messages/chat_message_list_item.dart:272`).
- The message decode caches are bounded (`lib/features/chat/screens/chat_ui_helpers.dart:116`).
- The sidebar list is a paged `SliverList` (`lib/features/chat/sidebar/sidebar_common.dart:539`).
- Composer keystrokes call `setState` only when the empty or fullscreen state
  flips (`lib/features/chat/screens/chat_ui_mobile.dart:1267`); drafts save
  through a 600 ms debounce (`lib/features/chat/composer/composer_draft_store.dart:127`).
- The model catalogue read is memoized in memory
  (`lib/features/model_selection/services/model_cache_service.dart:146`).
- Server: auth uses a local HS256 check and a token cache; the main upstream,
  Brave and crawler HTTP pools are shared; Supabase calls in the chat path run
  in threads.
- Agents: prompt-cache-stable system prompt, tool-result spill over 5 KB,
  deferred tools, capped relay reconnect backoff, SQLite with
  `synchronous=NORMAL`.
