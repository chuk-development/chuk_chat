# Flutter source map

Start at `lib/main.dart`. The top-level directory tells you who owns the
code. Look for an existing feature before adding a directory.

| Area | Responsibility |
| --- | --- |
| `lib/app/` | Startup, build configuration, desktop integration and the app shell |
| `lib/core/` | Network, platform adapters, encryption, database, files and diagnostics |
| `lib/shared/` | Reusable visual components, text, icons, layouts and themes |
| `lib/features/` | Product behavior and the screens, models and tests that describe it |
| `lib/l10n/` | Localization API and translations |

## Common changes

| Change | Start here |
| --- | --- |
| Build switches | `lib/app/config/platform_config.dart` |
| Chat or Agents navigation | `lib/app/shell/messenger_shell.dart` |
| Phone and desktop layout | `lib/features/chat/screens/` |
| Input, recording and follow-ups | `lib/features/chat/composer/` |
| Editing, scrolling and transcript restoration | `lib/features/chat/controllers/` |
| Bubbles, Markdown, charts and answer cards | `lib/features/chat/messages/` |
| Chat list and navigation | `lib/features/chat/sidebar/` |
| Queued sends and reconnection | `lib/features/chat/offline/` |
| Cache, payload, chat origin and sync | `lib/features/chat/storage/` |
| Streaming responses | `lib/features/chat/streaming/` |
| Agent conversations, trust and transport | `lib/features/agents/thread/`, `lib/features/agents/pairing/`, `lib/features/agents/relay/` |
| Files, versioning, preview and drawing | `lib/features/artifacts/` |
| Built-in tools and generated skills | `lib/features/tools/` |
| Web search order: free Exa/Parallel on the device, then Brave (`docs/WEB_SEARCH.md`) | `lib/features/tools/handlers/keyless_web_search.dart` |
| MCP and account integrations | `lib/features/connectors/` |
| Declarative response components | `lib/features/openui/` |
| Sign-in and recovery | `lib/features/authentication/` |
| Model picker and provider preferences | `lib/features/model_selection/` |
| Settings and workspace screens | `lib/features/settings/screens/`, `lib/features/workspaces/screens/` |
| Voice calls and Android assistant | `lib/features/voice/`, `lib/features/assistant/` |
| Generating and editing images | `lib/features/image_generation/` |
| Media and map rendering | `lib/features/media/`, `lib/features/maps/` |
| Scheduled tasks, dashboards and billing | `lib/features/automations/`, `lib/features/dashboard/`, `lib/features/payments/` |

## Adding code

Keep a widget near the behavior it presents. Move it into shared UI once
unrelated features use the same contract. Keep layout differences local.
Extract shared decisions into a controller or a function that can be tested
without mounting a screen. A Dart part shares private state with its library.
Use one when that relationship matters, for example for sealed relay events.

Mirror the owning directory under `test/` for new unit and widget tests.
Cross-feature scenarios, golden fixtures and older suites also live in
dedicated test folders. Search by imported package URI to find all consumers.
Run `dart tool/verify_doc_refs.dart` after moving a file.
