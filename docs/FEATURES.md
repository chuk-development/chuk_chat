# Features

## Free Messages
Non-subscribed users get **10 free messages** (lifetime, never reset).

**Flow:**
1. User sends message
2. Server checks credits (subscribed users)
3. If no credits → check free messages
4. If none → HTTP 402 error
5. On success → decrement count

**Files:**
- `migrations/free_messages.sql` - Database migration

## Projects
Workspaces for organizing chats with custom AI behavior.

**Features:**
- Custom name, description, system prompt
- Add existing chats to projects
- Upload encrypted files as context
- Files included in AI messages (up to 50KB)
- Project panel for managing files and instructions
- Mobile-friendly project management page

**Files:**
- `lib/features/workspaces/models/workspace_model.dart` - Data models (`Workspace`, `WorkspaceFile`)
- `lib/features/workspaces/services/workspace_storage_service.dart` - CRUD operations
- `lib/features/workspaces/services/workspace_message_service.dart` - Inject context into AI
- `lib/features/workspaces/screens/workspaces_page.dart` - Workspaces list
- `lib/features/workspaces/screens/workspace_detail_page.dart` - Workspace detail (tabs)
- `lib/features/workspaces/screens/workspace_management_page.dart` - Mobile workspace management
- `lib/features/workspaces/widgets/workspace_panel.dart` - Right-side settings panel (desktop)
- `lib/features/workspaces/widgets/workspace_file_viewer.dart` - File viewer dialog
- `lib/features/workspaces/widgets/workspace_selection_dropdown.dart` - Workspace dropdown in chat

**Switch:** a user setting, Settings > Personalization > Workspaces, off by
default (`lib/features/settings/services/workspaces_setting.dart`, stored per device).
There is no build flag: `FEATURE_WORKSPACES` and `FEATURE_PROJECTS` are gone.

## Image Generation
AI image generation through the `generate_image` tool. The API server
(`POST /v1/ai/image/generate`, form field `model`) runs every model on
OpenRouter with Zero Data Retention.

**Models** (`model` key, ~cost per 1 MP image, server bills the real price):
| Key | Model | ~Cost EUR | Use |
|-----|-------|-----------|-----|
| `krea` (default) | Krea 2 Large | 0.06 | Main model, high quality text-to-image |
| `turbo` | Krea 2 Medium Turbo | 0.015 | Fast, cheap |
| `hunyuan` | Hunyuan Image 3.5 | 0.01 | Open weights |
| `seedream` | Seedream 5 Lite | 0.04 | Best text / typography |
| `edit` | Krea K3 Edit | 0.02 per input image + output | Image-to-image only; `image_url` required (up to 8 URLs, one per line) |

Old keys still work as aliases: `quality`/`flux` -> `krea`, `ideogram` ->
`seedream`, `k3` -> `edit` (`normalizeImageModel` in
`lib/features/image_generation/image_generation.dart`).

**Size:** `aspect_ratio` (1:1, 16:9, ...) or an `image_size` preset
(square_hd, landscape_4_3, portrait_4_3, ...).

**Files:**
- `lib/features/settings/screens/customization_page.dart` - Settings UI

**Flag:** `--dart-define=FEATURE_IMAGE_GEN=true`

## Media Manager
View and manage stored images in Supabase Storage.

**Features:**
- Grid view of all encrypted images
- Multi-select for batch deletion
- Warning if image used in chats
- "Image deleted" placeholder in chats

**Files:**
- `lib/features/media/screens/media_manager_page.dart` - Main UI
- `lib/features/media/services/image_storage_service.dart` - `listUserImages()`, `findChatsUsingImage()`
- `lib/features/media/widgets/encrypted_image_widget.dart` - Deletion listener
- `lib/features/media/services/image_display_loader.dart` - Display copies (see below)

**How it works:**
1. Lists `.enc` files in `images/{user_id}/`
2. Decrypts and shows thumbnails
3. On delete: queries `encrypted_chats.image_paths` for references
4. Shows warning with chat names if used
5. After deletion: widgets show "Image deleted" placeholder

**Display copies (CHAT-236):** every tile (chat, media grid,
`EncryptedImageWidget`) loads through `ImageDisplayLoader`
(`lib/features/media/services/image_display_loader.dart`) with the size it draws at in
device pixels. It gets a copy whose short side is the next bucket of
`ImageDiskCache.displaySides` at or above that need, never the full picture
for a small tile. Lookup order: memory LRU (same `Uint8List` object, so
Flutter's ImageCache hits and the picture is in the first frame), disk
(`<hash>.s<side>`, `<hash>.dim`), the bucket's encrypted copy
`<id>.thm` (short side 640, compact binary envelope, written at upload and
once for older pictures), the full picture. Images are opened with the
table-based AES-GCM in `lib/core/encryption/aes_gcm_fast.dart` (one isolate hop).
Benchmark: `flutter test test/bench/encrypted_image_bench.dart`.


## Voice Transcription
Audio recording with transcription.

**Features:**
- Record audio with level monitoring
- Upload for transcription
- Optional auto-send after transcription

**Files:**
- `lib/features/chat/composer/audio_recording_handler.dart`
- Auto-send logic: `chat_ui_mobile.dart:~500`

## Theme Customization
Full theme customization with Supabase sync.

**Features:**
- Accent, icon, background colors
- Light/dark/system mode
- Film grain overlay

**Files:**
- `lib/features/settings/screens/theme_page.dart` - Settings UI
- `lib/features/settings/services/theme_settings_service.dart` - Sync service

## Auto Title Generation
AI-powered automatic chat title generation.

**Features:**
- Generates concise 2-6 word titles based on first message
- Uses Qwen3-8b model via Fireworks (fast and cheap)
- Customizable system prompt
- Toggle in customization settings

**Files:**
- `lib/features/chat/services/title_generation_service.dart` - Title generation service
- `lib/features/settings/screens/customization_page.dart` - Settings toggle

## Security Features

**Certificate Pinning:**
- SSL certificate pinning for API requests
- Protection against MITM attacks in production

**Rate Limiting:**
- API rate limiting to prevent abuse
- Upload rate limiting (10 uploads per 5 minutes)

**Files:**
- `lib/core/network/certificate_pinning.dart` - SSL pinning implementation
- `lib/core/network/api_rate_limiter.dart` - API rate limiting
- `lib/core/network/upload_rate_limiter.dart` - Upload rate limiting

## Desktop tray menu (`FEATURE_SYSTEM_TRAY`)

Menu content is plain data from `buildTrayMenu`
(`lib/app/desktop/tray_menu_model.dart`): New chat, Chats/Agents (Agents build
only), the last 5 chats, Show/Hide window, Settings, Quit. The native menu is
rebuilt (debounced) when chats, window state, UI language or app mode change.
Clicks reach the UI through `TrayActionBus`. A left click shows the window.

Trap: nativeapi (tray_manager 0.8) exports the Linux dbusmenu only when the
trigger is `clicked` or `rightClicked`. With the default `none` the item
announces `/NO_DBUSMENU` and the panel shows an empty menu. So
`setContextMenuTrigger` runs on every platform.

Headless check on Linux: own Xvfb, own session bus (`dbus-run-session`), a
fake `org.kde.StatusNotifierWatcher`, then `com.canonical.dbusmenu.GetLayout`
on `/StatusNotifierItem/Menu`. Run the app with `CHUK_MULTI_INSTANCE=1` and a
separate `HOME`, never with the owner's session.

## Debug panel (CHAT-258)

A live view of the chat on screen, for the owner's own device. Turn it on in
Settings > Developer options > Debug panel (Developer options must be on).
The switch is stored per device (`dev_debug_panel`) and is off by default.
While it is off, nothing is collected and the shell is not wrapped in
anything but a keyed subtree.

- Window at least 1400 px wide: the chat moves left and the panel is docked
  on the right (420 px). The close button hides it; the tab at the right edge
  brings it back. A narrower window or a phone: the tab opens the panel over
  the chat.
- Sections: renderer (red when the app draws in software: llvmpipe, softpipe,
  swrast), Now (state, elapsed, model and provider the server used, tokens,
  tok/s), Waterfall (per turn: send pressed, request, payload built, socket or
  relay write, first frame, first reasoning, first content, tool calls with
  their length, done, saved on the device, saved to the cloud; the slowest
  hop is yellow; server `timing` frames and the host's run time are shown as
  grey italic rows), Tools, Errors, Connection (multiplex socket, Agents
  relay, reconnects), Log. Tap a row to copy it; the copy icon copies the
  whole waterfall.
- Code: `lib/core/diagnostics/debug_trace_service.dart` (the bus, bounded
  rings, privacy scrub), `lib/features/settings/diagnostics/` (panel and host),
  `lib/core/diagnostics/renderer_info.dart` (the runner's GL renderer via
  `LinuxRendererInfo`, with a
  `/proc/self/maps` fallback on Linux). Hooks are one line each and start
  with `if (!on) return;`: `WebSocketChatService.sendStreamingChat`,
  `MultiplexConnection` (connect, write, timing, loss), the Agents transport
  (frames, relay write), the tool loop, the idle timer, the save handler and
  the two send entries.
- Other HTTP calls: `lib/core/diagnostics/debug_http_client.dart`. main() runs
  in `http.runWithClient`, so every `http.Client()` and `http.get` (models_info
  and the other api.chuk.chat routes) reports; Supabase gets a
  `DebugHttpClient`, `McpClient` wraps its client, `createSecureDio` adds a
  Dio interceptor. Status >= 400 or an exception is an error row
  (`<source> <METHOD> <status|type>`, `host/path - ms`); a success is an
  `http` log row. Only the method, host and path (no query, keys in the path
  masked), status, time and exception type are kept. Not covered: code that
  opens a `dart:io` `HttpClient` itself, and callbacks Flutter runs outside
  main()'s zone.
- Never stored: tokens, keys, passwords (masked by key name and by pattern).
  Message text only as a short preview.
