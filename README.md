<p align="center">
  <img src="assets/logo.svg" width="120" alt="Chuk Chat Logo">
</p>

<h1 align="center">Chuk Chat</h1>

<p align="center">
  Private AI That Actually Belongs to You
</p>

<p align="center">
  A simple monthly subscription, full control, no data mining.<br>
  Chat, write, code, research — powered entirely by transparent open-weight models.
</p>

<p align="center">
  <a href="https://chuk.chat">Website</a> &middot;
  <a href="https://chat.chuk.chat">Web App</a> &middot;
  <a href="https://docs.chuk.chat">Docs</a> &middot;
  <a href="https://github.com/chuk-development/chuk_chat/releases">Downloads</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/license-BSL--1.1-blue" alt="License: BSL 1.1">
  <img src="https://img.shields.io/badge/flutter-3.24+-02569B?logo=flutter" alt="Flutter 3.24+">
  <img src="https://img.shields.io/badge/platforms-Android%20%7C%20iOS%20%7C%20Linux%20%7C%20macOS%20%7C%20Windows%20%7C%20Web-brightgreen" alt="Platforms">
</p>

---

## Screenshots

<p align="center">
  <img src="assets/screenshots/screenshot_home_ui.webp" width="90%" alt="Clean chat interface">
</p>
<p align="center">
  <img src="assets/screenshots/screenshot_model_selection.webp" width="44%" alt="Model selection">
  <img src="assets/screenshots/screenshot_tool_calling_ui.webp" width="44%" alt="Tool calling">
</p>
<p align="center">
  <img src="assets/screenshots/screenshot_weather_ui.webp" width="44%" alt="Weather card">
  <img src="assets/screenshots/screenshot_bitcoin_chart.webp" width="44%" alt="Live charts">
</p>
<p align="center">
  <img src="assets/screenshots/screenshot_customization.webp" width="44%" alt="Customization">
  <img src="assets/screenshots/screenshot_theme_settings.webp" width="44%" alt="Theme settings">
</p>

### Mobile

<p align="center">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/01_chat.png" width="18%" alt="Chat with formatted output">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/02_tools.png" width="18%" alt="Web research with sources">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/03_models.png" width="18%" alt="Model selection">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/04_connectors.png" width="18%" alt="MCP connectors">
  <img src="fastlane/metadata/android/en-US/images/phoneScreenshots/05_theme.png" width="18%" alt="Theme settings">
</p>

## Why Chuk Chat?

We use only open-weight models — no black boxes and no silent data collection. You know exactly what runs your AI.

- **Clear monthly pricing** — One fee covers platform access and AI credits. No hidden costs.
- **Open-weight only** — DeepSeek, Llama, Mistral, Qwen, and more via [OpenRouter](https://openrouter.ai). No closed-source models. Aggregate usage is publicly visible on the [OpenRouter app page](https://openrouter.ai/apps?url=https%3A%2F%2Fgithub.com%2Fchuk-development%2Fchuk_chat) — token totals and models, zero personal data.
- **Privacy first** — Encrypted chats, no tracking, no profiling. Built like a tool, not a marketing funnel.
- **Your data, your control** — We store nothing you don't want. Fully deletable. Fully controllable. Fully yours.

## Features

### Core
- **End-to-End Encryption** — Server-synced chat data is encrypted client-side with AES-256-GCM before upload
- **Cross-Platform** — Android, iOS, Linux, macOS, Windows, and Web
- **Real-Time Streaming** — Watch AI responses as they're generated, with streaming preserved across chat switches
- **File Attachments** — Share images, PDFs, and documents with AI
- **Offline Support** — Access your chat history without a connection, with automatic network recovery and plaintext local cache for instant loading

### AI Tools
- **Tool Calling** — Built-in tool system with registry, executor, and per-tool settings. AI can call tools and display results inline
- **AI Image Generation** — Generate and edit images directly in chat
- **Interactive Maps** — AI responses with `<map>` blocks render inline maps with markers, places, and route polylines
- **Interactive Charts** — AI responses with `<chart>` blocks render inline charts (bar, line, pie, scatter, radar)
- **Weather Cards** — AI responses with `<weather>` blocks render rich weather cards with hourly forecast
- **Email Drafts** — AI responses with `<email>` blocks render email cards with "Open in Mail App" button
- **Spotify Control** — Play, pause, search, manage playlists and volume via OAuth-connected Spotify
- **Calendar & Reminders** — Create calendar events (native on Android/macOS, .ics on Linux/Windows) and set alarms/timers with notifications
- **Web Search & News** — Brave-powered web and news search with freshness controls
- **Weather, Places, Calculator, QR Codes, Notes** — Expanding set of built-in tool handlers
- **Multi-Pass Tool Call Rendering** — Interleaved content blocks show text and tool calls in correct chronological order with collapsible UI

### Account & Privacy
- **Multi-Step Account Deletion** — GDPR-compliant three-step deletion flow with password confirmation
- **In-App Update Checks** — Automatic version checking against GitHub Releases with platform-specific download links (APK, DEB, AppImage, DMG, EXE)

### UI & UX
- **Theme Customization** — Colors, backgrounds, dark/light mode, visual effects
- **Redesigned Reasoning UI** — Expandable accent-tinted cards for model reasoning and tool call details
- **Mobile Three-Pill Input** — Redesigned mobile input bar with separate attachment, text, and action pills
- **Audio Visualizer** — Gradient glow waveform with exponential scaling for voice recording
- **Unified Image Preview** — Consistent image viewer across desktop and mobile with copy-to-clipboard support
- **Debug Chat Copy** — Copy full chat contents (including reasoning, tool calls, model info) to clipboard for debugging

## Security & Privacy

- **Client-side encryption** — Chats synced to the server are encrypted on your device before upload
- **Zero-knowledge architecture** — We cannot read your chats, even if the server is compromised
- **Plaintext local cache** — Previously loaded chats are also cached locally in plaintext for instant loading and offline access; this cache is protected by your device account and OS sandbox, not by the chat encryption layer
- **Certificate pinning** — Protection against MITM attacks, including WebSocket connections
- **Image validation** — Magic-byte verification on uploaded images
- **No logging in production** — All debug logs are disabled in release builds

> **If you lose your password, all your chats are permanently lost.** There is no recovery mechanism by design — this ensures maximum privacy. Choose a strong password and store it safely.

### What is encrypted

| Data | Storage |
|------|---------|
| Chat messages | Encrypted before sync/storage on the server (AES-256-GCM). Previously loaded chats are also cached locally in plaintext for instant loading and offline access |
| Chat titles & metadata | Encrypted on the server. When cached locally for faster loading, they are stored in plaintext |
| Starred chat status | Encrypted on the server. When cached locally, it is stored in plaintext |
| Your encryption key | Stored locally only and never synced to the server. Uses secure storage where available, with local app-storage fallback on some desktop builds |

For detailed security information, see [SECURITY.md](SECURITY.md).

## Pricing

**€20/month** — all models, all platforms. Includes €16 in monthly AI credits; €4 covers infrastructure and platform access.

See [chuk.chat/en/pricing](https://chuk.chat/en/pricing) for details.

## Install on Linux (apt / dnf)

The signed package repository gives you updates through your package manager.

```bash
# Debian, Ubuntu, Linux Mint
sudo curl -fsSLo /usr/share/keyrings/chuk-chat.gpg https://chuk-development.github.io/chuk_chat/chuk-chat.gpg
sudo curl -fsSLo /etc/apt/sources.list.d/chuk-chat.sources https://chuk-development.github.io/chuk_chat/chuk-chat.sources
sudo apt update && sudo apt install chuk-chat
# update later: sudo apt update && sudo apt install --only-upgrade chuk-chat

# Fedora, RHEL
sudo rpm --import https://chuk-development.github.io/chuk_chat/chuk-chat.asc
sudo curl -fsSLo /etc/yum.repos.d/chuk-chat.repo https://chuk-development.github.io/chuk_chat/chuk-chat.repo
sudo dnf install chuk-chat
# update later: sudo dnf upgrade chuk-chat
```

The `.deb` and `.rpm` files on the [releases page](https://github.com/chuk-development/chuk_chat/releases) add this repository when you install them.

## Development

### Prerequisites

- **Flutter SDK** 3.24+ (includes Dart 3.9.2+)
- **Supabase** project ([supabase.com](https://supabase.com))

Platform-specific: Android Studio (Android), Xcode (iOS/macOS), Visual Studio 2022 (Windows).

### Setup

```bash
git clone https://github.com/chuk-development/chuk_chat.git
cd chuk_chat

cp .env.example .env
# Edit .env with your Supabase credentials

flutter pub get
./run.sh linux    # or: android, android-x64, android-vm [avd_name], ios, ios-vm, windows, macos, web
```

### Build

```bash
# Quick release build (loads credentials from .env)
flutter build apk --release \
  --dart-define-from-file=.env \
  --dart-define=PLATFORM_MOBILE=true

# Full release (all platforms)
./scripts/build-release.sh all
```

### Documentation

Full developer and architecture documentation is available at [docs.chuk.chat](https://docs.chuk.chat).

See also the [docs/](docs/) folder for build instructions, architecture, database schema, and more.

### Contributing

1. Fork the repo
2. Create a feature branch
3. Run `flutter analyze` and `dart format .`
4. Open a Pull Request

See [CONTRIBUTING.md](CONTRIBUTING.md) for details.

## Agents

The repository also holds the Agents platform: a team of persistent,
sandboxed AI agents you message tasks to. The Flutter app here is the
controller; the Python side lives in `agents/`. It is built behind the
`FEATURE_AGENTS` dart-define, so a plain build is the chat app and nothing
else.

A team of persistent, sandboxed AI agents you message tasks to. See the full
plan in [`docs/AGENTS_AGENT_PLATFORM_PLAN.md`](docs/AGENTS_AGENT_PLATFORM_PLAN.md).

The Flutter app is the repository root. The Python platform is `agents/`.

| Dir | What |
|-----|------|
| `agents/runtime/` | The Python agent runtime — the loop, tools, state, model client. |
| `agents/sandbox/` | Per-agent execution sandbox: `BaseEnvironment` ABC + backends, container lifecycle, base image. |
| `agents/manager/` | The host control plane — roster, lifecycle, scheduler, relay bridge. |
| `agents/executor/` | The task server the app talks to over the relay. |
| `agents/host/` | `cowork-host`: the local relay + pairing + CLI (`connect`, `run`, `status`). |
| `agents/common/` | Shared code — the E2E Agents frame crypto (Python twin of the Dart). |
| `agents/skills/` | The skills seeded into a new agent workspace. |
| `lib/`, `android/`, `linux/`, `test/` | The Flutter controller app (messenger/roster UI). |
| `scripts/` | `install.sh` and the systemd user unit. |
| `docs/` | The plan. |

Python: 3.12, managed with `uv`, tested with `pytest`. Flutter at the root.

Status: foundation build in progress.

### Install on your own machine

```bash
./scripts/install.sh          # checks docker, builds the base image, installs the service
cowork-host connect           # one-time pairing with the phone; then it runs by itself
```

`install.sh` is idempotent — run it again after `git pull` and nothing breaks.
`--dry-run` prints the plan without touching anything; `--help` lists the flags
(`--no-service`, `--no-env`, `--prefix`, …). It refuses to install a container
runtime behind your back: without `--install-runtime` it prints the one command
to run and stops **before** changing anything.

After the install:

| Command | What |
|---------|------|
| `cowork-host connect` | pair once (safe to re-run: an already paired host is left alone) |
| `cowork-host connect --pair` | pair a **different** device; the current one stops working |
| `cowork-host status` | paired? where is the state? what is the service doing? |
| `cowork-host run` | run in the foreground (this is what the systemd unit executes) |
| `systemctl --user status agents-manager` | the installed user service |

### The agent's container

Each agent gets one Debian container (`agents/sandbox/docker/Dockerfile`): passwordless
sudo, Python 3.12 + `uv`, git, tmux, and its host workspace bind-mounted at
`/workspace`. Containers are found by label, so they are reused across turns and
across Manager restarts, and an orphan reaper clears whatever a killed run left
behind. Build it by hand with:

```bash
docker build --build-context toolset=agents --build-context toolset-scripts=scripts \
  -t agents-base:latest agents/sandbox/docker
```

## Tech Stack

| Component | Technology |
|-----------|-----------|
| Framework | [Flutter](https://flutter.dev) (Dart) |
| Backend | [Supabase](https://supabase.com) |
| Encryption | AES-256-GCM with PBKDF2 key derivation |
| AI Models | [OpenRouter](https://openrouter.ai) |
| Hosting | Dokploy + Cloudflare |

## License

[Business Source License 1.1](LICENSE) — free for non-production use. Converts to GPL v3 after 3 years per release.

### Credits

- [OpenUI Lang](https://github.com/thesysdev/openui) by Thesys Inc. (MIT) — the language the AI uses for rich UI in answers.
- [openui_flutter](https://github.com/mtwichel/openui_flutter) by Very Good Ventures (MIT) — the Flutter parser and renderer, vendored in `vendor/openui*`.

## Links

- [Website](https://chuk.chat) — Product page & pricing
- [Web App](https://chat.chuk.chat) — Use Chuk Chat in the browser
- [Documentation](https://docs.chuk.chat) — Full docs
- [Privacy Policy](https://chuk.chat/en/privacy)
- [Status](https://status.chuk.chat)
- [Blog](https://chuk.chat/en/blog)
- [OpenRouter Usage Stats](https://openrouter.ai/apps?url=https%3A%2F%2Fgithub.com%2Fchuk-development%2Fchuk_chat) — Aggregate token usage and models used across all Chuk Chat users (no personal data)
