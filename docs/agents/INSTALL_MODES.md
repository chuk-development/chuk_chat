# Install modes: native and docker (CHAT-282)

There is one install for every machine. The two modes give the same
features. Only the place where the agent's commands run is different.

| Mode | Command | Use it for |
|---|---|---|
| native (default) | `scripts/install.sh` | The agent's own VPS, the Cloud Computer box. No second layer of virtualisation. |
| docker | `scripts/install.sh --docker` | A personal PC, a shared VPS. The agent cannot reach the user's other files. |

The app's install command is the bootstrap. It takes the same flags:

```bash
curl -fsSL https://api.chuk.chat/agents/install.sh | bash -s -- --token=<token>            # native
curl -fsSL https://api.chuk.chat/agents/install.sh | bash -s -- --token=<token> --docker   # docker
curl -fsSL https://api.chuk.chat/agents/install.sh | sudo bash -s -- --token=<token>       # VPS, as root
```

## How the mode is selected

1. `--docker` or `--native` (old name: `--sandbox docker|local`).
2. `AGENTS_SANDBOX_KIND` (`docker`, `local`).
3. A docker-only option (`--runtime`, `--image`, `--install-runtime`,
   `--force-rebuild`) selects docker.
4. The installed unit keeps its mode. A second run without a flag (an
   update, the bootstrap) never moves a docker install to native.
5. Else native.

The host process is the same in both modes. It always runs on the machine
(the relay, memory, MCP connectors, notifications, updates). Only the
agent's commands and its browser run in a container in docker mode.

## Native mode

* **As a normal user** (`install.sh` without root): a systemd user unit
  `agents-manager.service`, sandbox `local`, `AGENTS_LOCAL_ISOLATION=bwrap`.
  The toolset is installed in user space (step 5). The system packages
  need root one time: `sudo bash scripts/agents-toolset-install.sh --system`
  or `install.sh --system-deps`.
* **As root** (a VPS): install.sh makes the user `--agent-user` (default
  `chuk-agent`; no password, no sudo, no docker group; install.sh stops if
  the user is in `sudo`, `admin`, `wheel`, `adm`, `docker`, `lxd` or
  `root`). It installs the system half of the toolset, copies the host
  source to that user's state directory, runs itself again as that user,
  and writes the system unit `chuk-agents-host.service`
  (`scripts/chuk-agents-host.service`, `User=<agent user>`). The agent
  never runs as root. The bootstrap pairs as that user, then starts the
  unit.
* **Cloud Computer box**: unchanged. `chuk-box-setup` (api_server
  `services/cloud_box/box_files/`) runs the bootstrap as user `agent` with
  `--sandbox local --no-runtime --no-service` and has its own system unit.

## Docker mode

install.sh builds `agents-base:latest` and then `agents-browser:latest`
(`--no-browser-image` builds only the base). The unit uses
`agents-browser:latest` (`--tag` sets another image). Each image gets the
label `dev.chuk.agents.toolset-version` with the version of
`agents/toolset.toml`. An image with an older label is built again on the
next install.

The isolation is the same as before: one container per agent,
`--cap-drop ALL`, `--pids-limit`, the agent permissions (`sudo`, `network`,
`workspace_mount`) enforced by the container. The approval gates (CHAT-224)
are in the host and are the same in both modes.

## The toolset: one list

`agents/toolset.toml` is the only list of tools. `scripts/agents-toolset.py`
reads it (stdlib only). `scripts/agents-toolset-install.sh` installs it on a
native machine:

* `--system` (root): the apt packages, then `typst` and `pandoc` as pinned,
  SHA-256 checked binaries in `/usr/local/bin`.
* `--user` (the agent user): uv, the uv tools, `~/venv` with the Python
  libraries, Node.js in `~/.local/node`, `@playwright/mcp`, the Playwright
  Chromium. This is the layout of the Cloud Computer box. When all steps
  pass, `~/.config/chuk-agents/toolset-version` gets the list version.
* `--check`: lists what is missing.

The docker image must contain the same list (CHAT-283 builds it). A build
step can read the list:

```bash
python3 scripts/agents-toolset.py apt --mode docker --resolve
python3 scripts/agents-toolset.py pip --mode docker
python3 scripts/agents-toolset.py uv-tools --mode docker
python3 scripts/agents-toolset.py npm --mode docker
python3 scripts/agents-toolset.py pin playwright_mcp
```

`agents/host/tests/test_toolset_parity.py` fails when an entry is in one
mode only and has no `gap` id, when a gap id has no row in the table below,
or when a pin in a list is not the same as the pin in `[pins]`.

## Parity table

Sources: `agents/sandbox/docker/Dockerfile`, `Dockerfile.browser`,
`agents/sandbox/src/chuk_agents_sandbox/{local,bwrap,docker,policy}.py`,
`agents/host/src/chuk_agents_host/local_browser.py`,
`agents/executor/src/chuk_agents_executor/executor.py` (`_vnc_*`), api_server
`services/cloud_box/` (`TOOL_PACKAGES`, `chuk-box-agent-tools`,
`chuk-box-doc-tools`). Status of 2026-12-11.

| Capability | Docker (before) | Native / box (before) | Now |
|---|---|---|---|
| Shell, file tools | container, `docker exec` | `bash` on the machine, bwrap | same |
| Python | uv CPython 3.12, doc libs in system python | box: Ubuntu python3 + `~/venv`; PC native: none | both: 3.12 + the `[[pip]]` list |
| Python libs | 9 doc libs, pinned | box: 21 libs, not pinned | one list (`[[pip]]`) |
| Node.js | browser image only, NodeSource 26 | box: latest LTS tarball | both: major 26 |
| uv tools | yt-dlp | box: yt-dlp, gallery-dl, markitdown, playwright | one list (`[[uv_tool]]`) |
| ffmpeg, LibreOffice, qpdf | yes | box: yes | both |
| pandoc, typst | **no** | box: pinned binaries | both (`--system`) |
| OCR (tesseract), poppler, ghostscript, graphviz, imagemagick | **no** | box: yes | both |
| Fonts (Noto, CJK, emoji, Liberation) | dejavu only | box: yes | both |
| Chromium | browser image: Chrome stable (amd64) / CfT | box: `playwright install chromium`, not pinned | both: Playwright 1.65.2; docker amd64 keeps Chrome stable |
| Browser tools (`mcp__playwright__*`) | headed, in the container | headless on the host (CHAT-278), npx at first use | same; native: `@playwright/mcp` 0.0.85 preinstalled |
| Screenshots of pages | yes | yes (headless) | same |
| Live view (watch the browser) | Xvfb + x11vnc, bridged over `docker exec` | **no** | gap `live-view` |
| Login takeover | uses the live view | **no** | gap `live-view` |
| `sudo` / apt in the box | yes, with the `sudo` permission | **no** (bwrap sets `no_new_privs`) | gap `no-root-native` |
| Install more software | `sudo apt install`, pip anywhere | only in the workspace (bwrap: `/` read-only) | native: `uv pip install`, `uv tool install`, `npm -g` into the agent's own home (CHAT-290); `apt-user-install`: gap `native-readonly-home` |
| Background jobs, `terminal` (tmux) | live as long as the container | end with the call under bwrap | both: live as long as the environment (native: one long-lived bwrap, CHAT-290). Native jobs end when the host restarts. |
| Permissions enforced | all | bwrap: `network`, `workspace_mount`, `secrets_env` | gap `isolation-mechanism` |
| Host state directory | not visible to commands | readable by commands (`/` is bound read-only) | both: hidden (CHAT-290) |
| Skills, memory, MCP connectors, notifications | host side | host side | same |
| User browser (extension) | host side | host side | same |
| Signed updates (CHAT-263) | host side, `releases/current` | same | same; the release tree carries `agents/toolset.toml` |
| Toolset version check | none | none | image label / `toolset-version` file |
| Install command | `install.sh` (docker default) | box: bootstrap `--sandbox local` | `install.sh` native default, `--docker` |
| Runs as | the user | box: user `agent` (no root) | native as root: user `chuk-agent`, never root |

## Gaps (open, with the reason)

| Gap id | What is missing in one mode | Why, and the next step |
|---|---|---|
| `live-view` | Native has no live view and no login takeover. The browser is headless. | The executor reaches x11vnc and socat with `docker exec` (`_vnc_up`, `_vnc_open_bridge`, `_browser_windows`). Native needs a headed browser on a private Xvfb, x11vnc with a password file that the agent's commands cannot read (bwrap must hide it), and a local socat bridge. Cost: Xvfb + x11vnc + socat are small (~15 MB), so it is cheap in disk. The work is in the executor. Follow-up item. |
| `no-root-native` | Native agent has no `sudo`. | Security: on a VPS the agent must not be root. The toolset is installed before, so the agent needs root less often. |
| `isolation-mechanism` | Native uses bubblewrap, docker uses the container. | Not a tool gap. `bwrap` enforces `network` and `workspace_mount`; it cannot enforce `sudo` (always off). |
| `native-readonly-home` | Under bwrap `apt-user-install` cannot write `~/.local/apt`. | The shared tool folders stay read-only: the host runs programs from them outside the fence (`agents-host` in `~/.local/bin`, `npx`, the libraries in `~/.local/apt` on its `LD_LIBRARY_PATH`), so a writable tool folder is an escape. Python, uv tools and npm installs go to the agent's own home (CHAT-290). Follow-up: an `APT_USER_ROOT` in api_server's `apt-user-install` that points into `~/.agent/apt`. |

## The native fence (CHAT-290)

Before CHAT-290 a command under bwrap saw the whole file system read-only.
So a prompt injection could make the agent read the host state
(`host_device.key`, `account.json` with the account token, `secrets.enc`,
`paired.json`, the databases) and send it out. Background jobs and the
tmux terminal ended with each call, and the home was read-only.

Now (`agents/sandbox/src/chuk_agents_sandbox/bwrap.py`, `bwrap_keeper.py`,
`local.py`):

* **Deny by default.** A tmpfs covers `$HOME`, `$XDG_RUNTIME_DIR`, the state
  home wherever it is (`AGENTS_HOME`, `--workspace`: the host calls
  `hide_path`), `$XDG_CONFIG_HOME/chuk-agents`, `$XDG_STATE_HOME/chuk-agents`
  and `AGENTS_SANDBOX_HIDE` (extra paths, `:` separated). Bound back on top:
  the agent's own home, the tool folders read-only (`HOME_TOOL_DIRS`), the
  session directory, the workspace. `/etc/chuk-box/secret` is root-only (0600)
  and stays so.
* **Own home.** `<state home>/homes/<digest of the agent id>` is mounted
  writable at `$HOME`. It survives calls and host restarts. `~/.agent/venv`
  is a venv over the shared `~/venv` (its libraries come in by a `.pth`
  file); `PATH`, `VIRTUAL_ENV`, `UV_TOOL_DIR`, `UV_TOOL_BIN_DIR` and
  `NPM_CONFIG_PREFIX` point there. `TMPDIR` is the private `/tmp`.
* **One namespace per environment.** A keeper bwrap lives as long as the
  environment. Commands run in shell-channel loops inside it (the CHAT-238
  loop, over two FIFOs). Background jobs, adopted jobs and tmux live on;
  `kill -0` of a later call sees them. A stop or a timeout asks the keeper to
  signal the group. An escalated call (CHAT-224 approval) still gets a
  one-shot bwrap with the widened policy, which ends with it. A changed
  policy starts a new keeper between runs (as docker rebuilds its box).
  `AGENTS_SANDBOX_CHANNEL=0` turns the keeper off (one bwrap per call).
* **Fail closed.** `AGENTS_LOCAL_ISOLATION=bwrap` and bwrap cannot run: every
  command is refused (exit 126), never run bare. `auto` keeps the old
  fallback. `none` (no bwrap) has no fence at all: every command runs as the
  host user and CAN read the account token. Use `none` only on a machine
  where that is accepted; the installer sets `bwrap`.
* **Environment.** Unchanged allowlist (`child_env.py`): no `*TOKEN*`,
  `*KEY*`, `*SECRET*`, `AGENTS_*`, `CHUK_*`, `COWORK_*` reaches a command.
  The PID namespace hides the host process, so `/proc/<pid>/environ` and
  `/proc/<pid>/root` of the host are out of reach.
* **Tests:** `agents/sandbox/tests/test_bwrap_fence.py` (real bwrap).

### Rollout of CHAT-290

**Cloud box** (native, `--sandbox local`, `AGENTS_LOCAL_ISOLATION=bwrap`):

1. Push the commit to `master`; note `<sha>`.
2. `fleet_patch --command host --host-ref <sha> --unsigned-migration`
   (updates the host code on the box).
3. On the box: `sudo systemctl restart chuk-agents-host`.
4. Check: `journalctl -u chuk-agents-host -n 50` shows no "bwrap keeper did
   not start" and no "REFUSED". In a chat: `ls ~/.local/share/chuk-agents`
   shows only `agents`; `cat ~/.config/chuk-agents/host.env` fails;
   `sleep 300 &` then `jobs`/`ps` in the next message still shows it.
5. The first command of each agent creates `~/.agent/venv` (one time, about
   a second). Running background jobs of the old host end at the restart.

The AppArmor profile `chuk-bwrap` already allows bwrap's user namespace.
But the host unit must not set `ProtectKernelTunables=` (nor `ProtectProc=`,
`ProcSubset=`): it puts mounts over parts of `/proc`, and then the kernel
refuses bwrap a fresh `/proc` inside the service only ("Can't mount proc on
/newroot/proc: Operation not permitted"; a shell run works). The box had it
until CHAT-290, so the old code ran every command with NO fence there.
Removed from `scripts/chuk-agents-host.service` and api_server
`box_files/chuk-agents-host.service`; tests guard both. The refusal and
`agents-host doctor` now quote bwrap's own message.

**Owner PC** (docker, `--sandbox docker`): unaffected. The host runs no
local command there; only `hide_path` and `home_dir` are new arguments, and
the docker path does not use them. A host update is enough; nothing to
restart by hand beyond the normal update.

## Rollout

1. Owner PC: no change. The unit has `--sandbox docker`, so a re-run of
   install.sh keeps docker. The next `install.sh` run builds
   `agents-browser:latest` with the toolset label.
2. Cloud box: no change. It stays native. `chuk-box-setup` and
   `chuk-box-agent-tools` keep working. With a new `host_ref`, install.sh
   also runs the toolset user half (the same layout; a second run is
   quick). Later the box can drop `chuk-box-agent-tools` and use
   `agents-toolset-install.sh --user`.
3. CHAT-283: build the images from `agents/toolset.toml` (see "The toolset:
   one list"). The docker build context is `agents/sandbox/docker`, so the
   list must be copied in or the context widened.
