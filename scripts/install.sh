#!/usr/bin/env bash
# Agents host installer (§5: "install = one shell script + connect").
#
# ONE install for every machine, with the same features in both modes
# (CHAT-282, docs/agents/INSTALL_MODES.md):
#
#   (no flag)  native: the agent runs on this machine, under bubblewrap.
#              Right for the agent's own VPS and the Cloud Computer box: no
#              second layer of virtualisation, best performance. Run as root
#              on a VPS, it makes an unprivileged user for the agent
#              (--agent-user, default chuk-agent) and installs a system unit
#              that runs the host as that user. The agent never gets root.
#   --docker   the same features in a container per agent. Right for a
#              personal PC or a shared VPS, where the agent must not reach
#              the user's other files.
#
# A second run without a flag keeps the mode of the installed unit, so an
# update never moves a docker install to native.
#
# Steps, in this order:
#   1. preflight  — check everything it will need, and report ALL problems at
#                   once. Nothing is changed until every check passes, so a
#                   missing prerequisite can never leave a half-install behind.
#   2. image      — docker: build agents-base, then agents-browser (the
#                   Dockerfiles in agents/sandbox/docker/). native: skipped.
#   3. dirs       — create the state directory (0700). The host fills it.
#   4. env        — sync the Python environment with uv and install the
#                   launchers ``agents-host`` and ``cowork-host`` (an alias).
#   5. tools      — native: the toolset of agents/toolset.toml, the same list
#                   the docker image has (scripts/agents-toolset-install.sh).
#   6. service    — write the systemd **user** unit, enable and start it.
#                   ``Restart=always`` + ``WantedBy=default.target``: it starts
#                   with the user manager. Add ``--enable-linger`` (or run
#                   ``loginctl enable-linger``) so that happens at boot, not only
#                   at the first login.
#
# The state directory is ``$XDG_DATA_HOME/chuk-agents`` (``~/.local/share/
# chuk-agents``). Not ``~/.agents``: other tools (the ``skills`` CLI) own that
# one. A legacy ``~/.cowork``, or host files at the top of ``~/.agents``, are
# moved there by the host on its first start, so the pairing survives.
#
# No secret is written into the unit. The host takes the Supabase URL and anon
# key from the account token the app provisions; optional overrides go into
# ``~/.config/chuk-agents/host.env``, which the unit reads if it exists.
#
# It is idempotent: every step checks the current state first, and running the
# script twice changes nothing the second time. Use --dry-run to see the plan.
#
# It deliberately does NOT install a container runtime by itself. Doing that
# needs root and rewrites the user's system; the script tells you the one
# command to run instead. Pass --install-runtime to opt in.

set -euo pipefail

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "${SCRIPT_DIR}/.." && pwd)"
UNIT_TEMPLATE="${SCRIPT_DIR}/agents-manager.service"
UNIT_NAME="agents-manager.service"
SYSTEM_UNIT_TEMPLATE="${SCRIPT_DIR}/chuk-agents-host.service"
SYSTEM_UNIT_NAME="chuk-agents-host.service"
TOOLSET_INSTALL="${SCRIPT_DIR}/agents-toolset-install.sh"

# ---------------------------------------------------------------------------
# Defaults (override with flags or the environment)
# ---------------------------------------------------------------------------
DEFAULT_STATE_DIR="${XDG_DATA_HOME:-${HOME}/.local/share}/chuk-agents"
case "${XDG_DATA_HOME:-}" in /*|'') ;; *) DEFAULT_STATE_DIR="${HOME}/.local/share/chuk-agents" ;; esac
AGENTS_HOME="${AGENTS_HOME:-${COWORK_HOME:-${DEFAULT_STATE_DIR}}}"
BIN_DIR="${HOME}/.local/bin"
BASE_TAG="agents-base:latest"
BROWSER_TAG="agents-browser:latest"
IMAGE_TAG="${AGENTS_SANDBOX_IMAGE:-}"
PULL_IMAGE=""
RUNTIME="${AGENTS_RUNTIME:-}"
# The mode: a flag > AGENTS_SANDBOX_KIND > the installed unit > native.
MODE=""
case "${AGENTS_SANDBOX_KIND:-}" in
    docker) MODE=docker ;;
    local|native) MODE=native ;;
esac
DOCKER_HINT=0
ISOLATION="${AGENTS_LOCAL_ISOLATION:-bwrap}"
AGENT_USER="chuk-agent"
DO_TOOLS=1
DO_BROWSER_IMAGE=1
SYSTEM_DEPS=0
MODE_FLAG=0
STATE_DIR_GIVEN=0
DRY_RUN=0
DO_RUNTIME=1
DO_IMAGE=1
DO_ENV=1
DO_SERVICE=1
DO_START=1
INSTALL_RUNTIME=0
FORCE_REBUILD=0
ENABLE_LINGER=0

usage() {
    cat <<'EOF'
Usage: install.sh [--docker] [options]

Mode (the same features in both; docs/agents/INSTALL_MODES.md):
  (no flag)           native: the agent runs on this machine, under
                      bubblewrap. For the agent's own VPS or Cloud Computer.
                      As root it makes the user --agent-user and a system unit;
                      the agent never runs as root.
  --docker            the agent runs in a container. For a personal PC or a
                      shared VPS: the agent cannot reach your other files.
  --native            native, said out loud (to change a docker install)
  --sandbox KIND      old name: docker = --docker, local = --native

  A second run without a mode flag keeps the mode of the installed unit.

Common:
  --prefix DIR        the host state directory (default $AGENTS_HOME, else
                      ~/.local/share/chuk-agents); --state-dir is the same
  --bin-dir DIR       where the agents-host / cowork-host launchers go
                      (default ~/.local/bin)
  --no-env            skip the Python environment and the native toolset
  --no-service        do not touch systemd (the unit file is still written)
  --no-start          install and enable the service but do not start it
  --enable-linger     run 'loginctl enable-linger' so the user service starts
                      at boot, before anybody logs in
  --dry-run           print every action, change nothing
  -h, --help          this text

Native only:
  --agent-user NAME   the user the agent runs as when install.sh runs as root
                      (default chuk-agent; made when missing, never gets sudo)
  --isolation MODE    bwrap (default) | auto | none: how agent commands are
                      fenced (AGENTS_LOCAL_ISOLATION)
  --no-tools          skip the toolset (agents/toolset.toml)
  --system-deps       install the toolset's apt packages with sudo
                      (as root this always happens)

Docker only:
  --tag REF           the image the service uses (default agents-browser:latest)
  --image REF         pull this prebuilt image and tag it, instead of building
  --runtime BIN       container runtime to use (default: docker, else podman)
  --install-runtime   install the container runtime if missing (needs sudo)
  --force-rebuild     rebuild the images even if they already exist
  --no-browser-image  build only agents-base (no browser, no live view)
  --no-runtime        skip the container-runtime check (implies --no-image)
  --no-image          skip building/pulling the images

After a successful install, pair the phone once:

    agents-host connect

(cowork-host is the same command under its old name.) From then on the
systemd service runs the host automatically, and restarts it when it
stops. To start the user service at boot without a login, once:

    loginctl enable-linger "$USER"
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --prefix|--state-dir) AGENTS_HOME="${2:?$1 needs a directory}"; STATE_DIR_GIVEN=1; shift 2 ;;
        --prefix=*|--state-dir=*) AGENTS_HOME="${1#*=}"; STATE_DIR_GIVEN=1; shift ;;
        --bin-dir) BIN_DIR="${2:?--bin-dir needs a directory}"; shift 2 ;;
        --bin-dir=*) BIN_DIR="${1#*=}"; shift ;;
        --enable-linger) ENABLE_LINGER=1; shift ;;
        --docker) MODE=docker; MODE_FLAG=1; shift ;;
        --native) MODE=native; MODE_FLAG=1; shift ;;
        --tag) IMAGE_TAG="${2:?--tag needs a reference}"; shift 2 ;;
        --tag=*) IMAGE_TAG="${1#*=}"; shift ;;
        # The options below exist only for docker: they choose it, unless a
        # mode flag says otherwise.
        --image) PULL_IMAGE="${2:?--image needs a reference}"; DOCKER_HINT=1; shift 2 ;;
        --image=*) PULL_IMAGE="${1#*=}"; DOCKER_HINT=1; shift ;;
        --runtime) RUNTIME="${2:?--runtime needs a binary}"; DOCKER_HINT=1; shift 2 ;;
        --runtime=*) RUNTIME="${1#*=}"; DOCKER_HINT=1; shift ;;
        --sandbox|--sandbox=*)
            if [ "$1" = --sandbox ]; then kind="${2:?--sandbox needs a kind}"; shift 2; else kind="${1#*=}"; shift; fi
            case "${kind}" in
                docker) MODE=docker; MODE_FLAG=1 ;;
                local|native) MODE=native; MODE_FLAG=1 ;;
                *) printf 'install.sh: --sandbox must be docker or local, got %s\n' "${kind}" >&2; exit 2 ;;
            esac ;;
        --agent-user) AGENT_USER="${2:?--agent-user needs a name}"; shift 2 ;;
        --agent-user=*) AGENT_USER="${1#*=}"; shift ;;
        --isolation) ISOLATION="${2:?--isolation needs a mode}"; shift 2 ;;
        --isolation=*) ISOLATION="${1#*=}"; shift ;;
        --no-tools) DO_TOOLS=0; shift ;;
        --system-deps) SYSTEM_DEPS=1; shift ;;
        --no-browser-image) DO_BROWSER_IMAGE=0; shift ;;
        --install-runtime) INSTALL_RUNTIME=1; DOCKER_HINT=1; shift ;;
        --force-rebuild) FORCE_REBUILD=1; DOCKER_HINT=1; shift ;;
        --no-runtime) DO_RUNTIME=0; DO_IMAGE=0; shift ;;
        --no-image) DO_IMAGE=0; shift ;;
        --no-env) DO_ENV=0; shift ;;
        --no-service) DO_SERVICE=0; shift ;;
        --no-start) DO_START=0; shift ;;
        --dry-run) DRY_RUN=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'install.sh: unknown option %s\n\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
done

case "${ISOLATION}" in
    bwrap|auto|none) ;;
    *) printf 'install.sh: --isolation must be bwrap, auto or none, got %s\n' "${ISOLATION}" >&2; exit 2 ;;
esac
if ! [[ "${AGENT_USER}" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
    printf 'install.sh: --agent-user must be a plain user name, got %s\n' "${AGENT_USER}" >&2
    exit 2
fi

LAUNCHER="${BIN_DIR}/agents-host"
ALIAS_LAUNCHER="${BIN_DIR}/cowork-host"
UNIT_DIR="${XDG_CONFIG_HOME:-${HOME}/.config}/systemd/user"
UNIT_PATH="${UNIT_DIR}/${UNIT_NAME}"
HOST_PROJECT="${REPO_ROOT}/agents/host"
VENV_BIN="${HOST_PROJECT}/.venv/bin/agents-host"

# ---------------------------------------------------------------------------
# Output helpers
# ---------------------------------------------------------------------------
say()  { printf '  %s\n' "$*"; }
step() { printf '\n[%s] %s\n' "$1" "$2"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

run() {
    if [ "${DRY_RUN}" -eq 1 ]; then
        printf '  would run: %s\n' "$*"
        return 0
    fi
    "$@"
}

# Write a file only when its content differs (idempotence), honour --dry-run.
write_file() {
    local path="$1" mode="$2" content="$3"
    if [ -f "${path}" ] && [ "$(cat -- "${path}" 2>/dev/null)" = "${content}" ]; then
        say "unchanged: ${path}"
        return 0
    fi
    if [ "${DRY_RUN}" -eq 1 ]; then
        printf '  would write: %s\n' "${path}"
        return 0
    fi
    mkdir -p -- "$(dirname -- "${path}")"
    printf '%s\n' "${content}" > "${path}"
    chmod "${mode}" "${path}"
    say "wrote: ${path}"
}

# ---------------------------------------------------------------------------
# Mode: native (default) or docker
# ---------------------------------------------------------------------------
# A flag or AGENTS_SANDBOX_KIND wins. Else a docker-only option (--runtime,
# --image, ...) means docker. Else the installed unit keeps its mode, so a
# re-run (an update, the bootstrap) never moves a docker install to native.
# Else native.
installed_mode() {
    [ -f "${UNIT_PATH}" ] || return 1
    if grep -Eq -- '--sandbox docker( |$)' "${UNIT_PATH}"; then
        printf 'docker'
    else
        printf 'native'
    fi
}
MODE_WHY="flag"
if [ -z "${MODE}" ]; then
    if [ "${DOCKER_HINT}" -eq 1 ]; then
        MODE=docker
        MODE_WHY="a docker-only option was given"
    elif MODE="$(installed_mode)"; then
        MODE_WHY="kept from ${UNIT_PATH}"
    else
        MODE=native
        MODE_WHY="default"
    fi
elif [ "${MODE_FLAG}" -eq 0 ]; then
    MODE_WHY="AGENTS_SANDBOX_KIND"
fi
if [ "${MODE}" = docker ]; then
    SANDBOX_KIND=docker
    if [ -z "${IMAGE_TAG}" ]; then
        if [ "${DO_BROWSER_IMAGE}" -eq 1 ]; then IMAGE_TAG="${BROWSER_TAG}"; else IMAGE_TAG="${BASE_TAG}"; fi
    fi
else
    SANDBOX_KIND=local
    # Native needs no container runtime and no image.
    DO_RUNTIME=0
    DO_IMAGE=0
    [ -n "${IMAGE_TAG}" ] || IMAGE_TAG="${BASE_TAG}"
fi

# ---------------------------------------------------------------------------
# Native as root: the agent gets its own unprivileged user (never root)
# ---------------------------------------------------------------------------
# Root makes the user, installs the system half of the toolset, copies the
# host source into that user's state directory, runs THIS script again as
# that user (native, no user service), and installs a system unit with
# User=<agent user>. The same shape as the Cloud Computer box.
root_native_install() {
    local user="${AGENT_USER}" home src state groups
    say "native install as root: the agent runs as user ${user}, never as root"
    [ "${STATE_DIR_GIVEN:-0}" -eq 0 ] || die "--prefix is for a user install; as root the state goes to ~${user}/.local/share/chuk-agents"
    command -v runuser >/dev/null 2>&1 || die "runuser is needed (util-linux)"
    if ! getent passwd "${user}" >/dev/null 2>&1; then
        say "create user ${user} (no sudo, no password, no docker group)"
        run useradd --create-home --shell /bin/bash --user-group "${user}"
    else
        say "user ${user} exists"
    fi
    if getent passwd "${user}" >/dev/null 2>&1; then
        groups="$(id -nG "${user}" | tr ' ' '\n')"
        if printf '%s\n' "${groups}" | grep -xEq 'sudo|admin|wheel|adm|docker|lxd|root'; then
            die "user ${user} is in a privileged group ($(printf '%s' "${groups}" | tr '\n' ' ')); the agent must not have root"
        fi
        [ "$(id -u "${user}")" -ne 0 ] || die "user ${user} is root"
        home="$(getent passwd "${user}" | cut -d: -f6)"
    else
        home="/home/${user}"
    fi
    state="${home}/.local/share/chuk-agents"
    src="${state}/src"

    if [ "${DO_TOOLS}" -eq 1 ] && [ "${DO_ENV}" -eq 1 ]; then
        say "toolset, system half (apt + pinned typst/pandoc)"
        if [ "${DRY_RUN}" -eq 1 ]; then
            bash "${TOOLSET_INSTALL}" --system --dry-run
        else
            bash "${TOOLSET_INSTALL}" --system
        fi
    fi

    if [ "$(CDPATH= cd -- "${src}" 2>/dev/null && pwd -P || true)" != "$(cd -- "${REPO_ROOT}" && pwd -P)" ]; then
        say "copy the host source to ${src}"
        if [ "${DRY_RUN}" -eq 0 ]; then
            install -d -m 0700 -o "${user}" -g "${user}" "${home}/.local" "${home}/.local/share" "${state}"
            rm -rf -- "${src}.new"
            install -d -m 0755 -o "${user}" -g "${user}" "${src}.new"
            local paths=() p
            for p in agents scripts tools/agents-extension-mcp; do
                [ -e "${REPO_ROOT}/${p}" ] && paths+=("${p}")
            done
            tar -C "${REPO_ROOT}" --exclude=.venv --exclude=__pycache__ --exclude=.pytest_cache \
                --exclude='*.pyc' --exclude=node_modules -cf - "${paths[@]}" \
                | tar -C "${src}.new" -xf -
            chown -R "${user}:${user}" "${src}.new"
            if [ -d "${src}/agents/host/.venv" ] && [ ! -L "${src}" ]; then
                mv -- "${src}/agents/host/.venv" "${src}.new/agents/host/.venv"
            fi
            if [ -L "${src}" ]; then rm -f -- "${src}"; else rm -rf -- "${src}"; fi
            mv -- "${src}.new" "${src}"
        fi
    fi

    local as_user=(runuser -u "${user}" -- /usr/bin/env -i
        HOME="${home}" USER="${user}" LOGNAME="${user}" SHELL=/bin/bash LANG=C.UTF-8
        PATH="${home}/.local/bin:/usr/local/bin:/usr/bin:/bin")
    if [ "${DO_TOOLS}" -eq 1 ] && [ "${DO_ENV}" -eq 1 ]; then
        say "toolset, user half (as ${user})"
        if [ "${DRY_RUN}" -eq 1 ]; then
            say "would run as ${user}: ${src}/scripts/agents-toolset-install.sh --user"
        else
            "${as_user[@]}" bash "${src}/scripts/agents-toolset-install.sh" --user \
                || warn "some toolset steps failed (see above); the host still works"
        fi
    fi
    local inner=(--native --no-service --no-tools --isolation "${ISOLATION}")
    [ "${DO_ENV}" -eq 1 ] || inner+=(--no-env)
    say "install the host as ${user}"
    if [ "${DRY_RUN}" -eq 1 ]; then
        say "would run as ${user}: ${src}/scripts/install.sh ${inner[*]}"
    else
        "${as_user[@]}" bash "${src}/scripts/install.sh" "${inner[@]}"
    fi

    # The system unit: the host as ${user}, never as root.
    local unit="/etc/systemd/system/${SYSTEM_UNIT_NAME}" body
    body="$(sed \
        -e "s|@USER@|${user}|g" \
        -e "s|@HOME@|${home}|g" \
        -e "s|@ISOLATION@|${ISOLATION}|g" \
        -- "${SYSTEM_UNIT_TEMPLATE}")"
    write_file "${unit}" 0644 "${body}"
    if [ "${DO_SERVICE}" -eq 1 ]; then
        run systemctl daemon-reload
        run systemctl enable "${SYSTEM_UNIT_NAME}"
        if [ "${DO_START}" -eq 1 ]; then
            run systemctl restart "${SYSTEM_UNIT_NAME}"
        fi
    else
        say "systemd not touched (--no-service); the unit file is in place"
    fi
    printf '\nAgents is installed (native, user %s).\n\n' "${user}"
    printf 'Pair it once (the token comes from the Chuk app):\n\n'
    printf '    sudo -u %s %s/.local/bin/agents-host connect --no-service\n' "${user}" "${home}"
    printf '    sudo systemctl restart %s\n\n' "${SYSTEM_UNIT_NAME}"
}

# ---------------------------------------------------------------------------
# 1. Preflight — collect every problem, then decide
# ---------------------------------------------------------------------------
PROBLEMS=()
problem() { PROBLEMS+=("$1"); }

detect_runtime() {
    if [ -n "${RUNTIME}" ]; then
        command -v "${RUNTIME}" >/dev/null 2>&1 && { printf '%s' "${RUNTIME}"; return 0; }
        return 1
    fi
    for candidate in docker podman; do
        if command -v "${candidate}" >/dev/null 2>&1; then
            printf '%s' "${candidate}"
            return 0
        fi
    done
    return 1
}

runtime_install_hint() {
    if command -v apt-get >/dev/null 2>&1; then
        printf 'curl -fsSL https://get.docker.com | sudo sh && sudo usermod -aG docker %s' "${USER:-$(id -un)}"
    elif command -v dnf >/dev/null 2>&1; then
        printf 'sudo dnf install -y docker && sudo systemctl enable --now docker'
    elif command -v pacman >/dev/null 2>&1; then
        printf 'sudo pacman -S --needed docker && sudo systemctl enable --now docker'
    else
        printf 'install Docker or Podman with your package manager'
    fi
}

install_runtime() {
    command -v curl >/dev/null 2>&1 || die "curl is needed to install the container runtime"
    command -v sudo >/dev/null 2>&1 || die "sudo is needed to install the container runtime"
    say "installing Docker via get.docker.com (needs sudo)"
    run bash -c 'curl -fsSL https://get.docker.com | sudo sh'
    run sudo usermod -aG docker "${USER:-$(id -un)}"
    warn "group membership applies to NEW logins: log out and back in, or run 'newgrp docker', then re-run install.sh"
}

if [ "${MODE}" = native ] && [ "$(id -u)" -eq 0 ]; then
    root_native_install
    exit 0
fi

step 1/6 "preflight"
say "mode: ${MODE} (${MODE_WHY})"

RUNTIME_BIN=""
if [ "${DO_RUNTIME}" -eq 1 ]; then
    if RUNTIME_BIN="$(detect_runtime)"; then
        say "container runtime: ${RUNTIME_BIN} ($(command -v "${RUNTIME_BIN}"))"
    elif [ "${INSTALL_RUNTIME}" -eq 1 ]; then
        install_runtime
        RUNTIME_BIN="$(detect_runtime)" || problem "the container runtime is still missing after installing it"
    else
        problem "no container runtime found. Install one:
      $(runtime_install_hint)
    ...or re-run with --install-runtime, or with --no-runtime to skip this."
    fi
    if [ -n "${RUNTIME_BIN}" ] && ! "${RUNTIME_BIN}" info >/dev/null 2>&1; then
        problem "${RUNTIME_BIN} is installed but its daemon does not answer.
      Start it (sudo systemctl enable --now docker) and make sure '${USER:-$(id -un)}'
      is in the 'docker' group (sudo usermod -aG docker ${USER:-$(id -un)}, then re-login)."
    fi
elif [ "${MODE}" = native ]; then
    say "container runtime: not needed (native)"
else
    say "container runtime: check skipped (--no-runtime)"
fi

if [ "${MODE}" = native ]; then
    if [ "${ISOLATION}" = bwrap ] && ! command -v bwrap >/dev/null 2>&1; then
        warn "bubblewrap (bwrap) is missing: agent commands would run WITHOUT a fence.
      Install it (sudo apt-get install bubblewrap), or re-run with --system-deps."
    fi
    if [ "${DO_TOOLS}" -eq 1 ] && [ "${DO_ENV}" -eq 1 ] && ! command -v python3 >/dev/null 2>&1; then
        problem "python3 is needed to read agents/toolset.toml. Install it, or re-run with --no-tools."
    fi
fi

if [ "${DO_IMAGE}" -eq 1 ] && [ -z "${PULL_IMAGE}" ] && [ ! -f "${REPO_ROOT}/agents/sandbox/docker/Dockerfile" ]; then
    problem "agents/sandbox/docker/Dockerfile is missing — run install.sh from a full checkout"
fi

if [ "${DO_ENV}" -eq 1 ]; then
    if command -v uv >/dev/null 2>&1; then
        say "uv: $(uv --version 2>/dev/null || echo present)"
    else
        problem "uv is not installed. Install it:
      curl -fsSL https://astral.sh/uv/install.sh | sh
    ...or re-run with --no-env to skip the Python environment."
    fi
    [ -f "${HOST_PROJECT}/pyproject.toml" ] || problem "agents/host/pyproject.toml is missing — run install.sh from a full checkout"
fi

if [ "${DO_SERVICE}" -eq 1 ]; then
    [ -f "${UNIT_TEMPLATE}" ] || problem "unit template ${UNIT_TEMPLATE} is missing"
    if ! command -v systemctl >/dev/null 2>&1; then
        problem "systemctl not found: this host has no systemd.
      Re-run with --no-service and start 'agents-host run' yourself."
    elif ! systemctl --user show-environment >/dev/null 2>&1; then
        problem "the systemd **user** instance is not reachable (no session bus).
      Enable it (sudo loginctl enable-linger ${USER:-$(id -un)}) and log in again,
      or re-run with --no-service."
    fi
fi

# Writability: the parent must exist and accept new entries, or we would fail
# halfway through creating things.
check_writable_parent() {
    local target="$1" label="$2" parent
    parent="$(dirname -- "${target}")"
    while [ ! -e "${parent}" ] && [ "${parent}" != "/" ]; do
        parent="$(dirname -- "${parent}")"
    done
    [ -w "${parent}" ] || problem "${label}: ${parent} is not writable by $(id -un)"
}
check_writable_parent "${AGENTS_HOME}" "state directory"
check_writable_parent "${BIN_DIR}/x" "launcher directory"
if [ "${DO_SERVICE}" -eq 1 ]; then
    check_writable_parent "${UNIT_DIR}" "systemd user unit directory"
fi

if [ "${#PROBLEMS[@]}" -gt 0 ]; then
    printf '\ninstall.sh stopped BEFORE changing anything. %s problem(s):\n\n' "${#PROBLEMS[@]}" >&2
    for p in "${PROBLEMS[@]}"; do printf '  * %s\n' "${p}" >&2; done
    printf '\n' >&2
    exit 1
fi
say "all checks passed"
if [ "${DRY_RUN}" -eq 1 ]; then
    say "DRY RUN: nothing below is actually executed"
fi

# ---------------------------------------------------------------------------
# 2. Base image
# ---------------------------------------------------------------------------
step 2/6 "agent images"
# The docker images carry the toolset version (agents/toolset.toml) as a
# label. An image with an older label is built again, so the container never
# lags behind the native list.
TOOLSET_VERSION="$(python3 "${SCRIPT_DIR}/agents-toolset.py" version 2>/dev/null || echo unknown)"
TOOLSET_LABEL="dev.chuk.agents.toolset-version"
image_current() {
    local tag="$1" have
    [ "${FORCE_REBUILD}" -eq 0 ] && [ "${DRY_RUN}" -eq 0 ] || return 1
    have="$("${RUNTIME_BIN}" image inspect -f "{{ index .Config.Labels \"${TOOLSET_LABEL}\" }}" "${tag}" 2>/dev/null)" || return 1
    [ "${have}" = "${TOOLSET_VERSION}" ]
}
build_image() {
    local tag="$1" file="$2"
    shift 2
    if image_current "${tag}"; then
        say "${tag} is current (toolset ${TOOLSET_VERSION}) — keeping it (--force-rebuild to rebuild)"
        return 0
    fi
    say "building ${tag} from agents/sandbox/docker/${file}"
    # The toolset list and its installer live outside the build context; the
    # Dockerfile reads them from two named contexts (CHAT-283).
    run "${RUNTIME_BIN}" build -t "${tag}" -f "${REPO_ROOT}/agents/sandbox/docker/${file}" \
        --build-context "toolset=${REPO_ROOT}/agents" \
        --build-context "toolset-scripts=${REPO_ROOT}/scripts" \
        --label "${TOOLSET_LABEL}=${TOOLSET_VERSION}" "$@" "${REPO_ROOT}/agents/sandbox/docker"
}
if [ "${MODE}" = native ]; then
    say "not needed (native: the toolset is installed on this machine, step 5)"
elif [ "${DO_IMAGE}" -eq 0 ]; then
    say "skipped (--no-image)"
elif [ -n "${PULL_IMAGE}" ]; then
    say "pulling ${PULL_IMAGE} and tagging it ${IMAGE_TAG}"
    run "${RUNTIME_BIN}" pull "${PULL_IMAGE}"
    run "${RUNTIME_BIN}" tag "${PULL_IMAGE}" "${IMAGE_TAG}"
else
    build_image "${BASE_TAG}" Dockerfile
    if [ "${DO_BROWSER_IMAGE}" -eq 1 ]; then
        build_image "${BROWSER_TAG}" Dockerfile.browser --build-arg "BASE_IMAGE=${BASE_TAG}"
        final="${BROWSER_TAG}"
    else
        say "no browser image (--no-browser-image): no browser and no live view"
        final="${BASE_TAG}"
    fi
    if [ "${IMAGE_TAG}" != "${final}" ]; then
        say "tagging ${final} as ${IMAGE_TAG}"
        run "${RUNTIME_BIN}" tag "${final}" "${IMAGE_TAG}"
    fi
fi

# ---------------------------------------------------------------------------
# 3. Directories
# ---------------------------------------------------------------------------
step 3/6 "directories"
# Only the state directory itself: the host creates what it needs inside, and
# moves a legacy state into it on its first start.
for dir in "${AGENTS_HOME}" "${BIN_DIR}"; do
    if [ -d "${dir}" ]; then
        say "exists: ${dir}"
    else
        say "create: ${dir}"
        run mkdir -p "${dir}"
    fi
done
# The state directory holds the channel key and the device seed; owner only.
if [ "${DRY_RUN}" -eq 1 ] || [ "$(stat -c '%a' -- "${AGENTS_HOME}" 2>/dev/null)" != "700" ]; then
    run chmod 700 "${AGENTS_HOME}"
fi

# ---------------------------------------------------------------------------
# 4. Python environment + launcher
# ---------------------------------------------------------------------------
step 4/6 "python environment"
if [ "${DO_ENV}" -eq 0 ]; then
    say "skipped (--no-env)"
else
    say "uv sync --project ${HOST_PROJECT}"
    run uv sync --project "${HOST_PROJECT}"
    # The Hindsight memory sidecar has its own venv (~900 MB, no torch).
    # Sync it here, or the host's first start downloads it and can run past
    # its start timeout.
    MEMORY_PROJECT="${REPO_ROOT}/agents/memory"
    if [ -f "${MEMORY_PROJECT}/pyproject.toml" ]; then
        say "uv sync --project ${MEMORY_PROJECT}"
        run uv sync --project "${MEMORY_PROJECT}"
    fi
fi

# The launcher is what systemd and the user's shell call. It is a wrapper, not a
# copy, so an updated checkout is picked up without reinstalling.
#
# The launcher also carries the start guard of signed updates (CHAT-263,
# docs/agents/HOST_UPDATES.md): a new release that fails to start three times
# goes back to the previous one. Same text as render_launcher() in
# agents/host/src/chuk_agents_host/updates/installer.py (a test compares).
GUARD_HOME_Q="$(printf '%q' "${AGENTS_HOME}")"
VENV_BIN_Q="$(printf '%q' "${VENV_BIN}")"
LAUNCHER_BODY="$(cat <<EOF
#!/usr/bin/env bash
# Generated by agents install.sh — edit the checkout, not this file.
set -euo pipefail
# chuk-update-guard v1: a new host release that fails to start 3 times
# goes back to the previous one (docs/agents/HOST_UPDATES.md).
H=${GUARD_HOME_Q}
U="\$H/update"
if [ -f "\$U/trial" ] && [ -f "\$U/previous" ]; then
    n="\$(cat "\$U/trial_starts" 2>/dev/null || true)"
    case "\$n" in ''|*[!0-9]*) n=0 ;; esac
    n=\$((n + 1))
    printf '%s\\n' "\$n" > "\$U/trial_starts"
    if [ "\$n" -gt 3 ]; then
        ln -sfn "\$(head -n 1 "\$U/previous")" "\$H/.current.guard"
        mv -fT "\$H/.current.guard" "\$H/current"
        mv -f "\$U/trial" "\$U/guard_rolled_back"
        rm -f "\$U/trial_starts"
    fi
fi
exec ${VENV_BIN_Q} "\$@"
EOF
)"
write_file "${LAUNCHER}" 0755 "${LAUNCHER_BODY}"
ALIAS_BODY="#!/usr/bin/env bash
# Generated by agents install.sh — the pre-rename name of agents-host.
exec \"${LAUNCHER}\" \"\$@\""
write_file "${ALIAS_LAUNCHER}" 0755 "${ALIAS_BODY}"
say "launcher: ${LAUNCHER} (alias: ${ALIAS_LAUNCHER})"
case ":${PATH}:" in
    *":${BIN_DIR}:"*) ;;
    *) warn "${BIN_DIR} is not on PATH; call ${LAUNCHER} by its full path, or add it to PATH" ;;
esac

# ---------------------------------------------------------------------------
# 5. Toolset (native): the same list the docker image has
# ---------------------------------------------------------------------------
step 5/6 "toolset (agents/toolset.toml)"
if [ "${MODE}" = docker ]; then
    say "in the image (step 2)"
elif [ "${DO_ENV}" -eq 0 ]; then
    say "skipped (--no-env)"
elif [ "${DO_TOOLS}" -eq 0 ]; then
    say "skipped (--no-tools)"
else
    TOOLSET_ARGS=()
    [ "${DRY_RUN}" -eq 0 ] || TOOLSET_ARGS+=(--dry-run)
    if [ "${SYSTEM_DEPS}" -eq 1 ]; then
        say "system half with sudo (--system-deps)"
        run sudo bash "${TOOLSET_INSTALL}" --system \
            || warn "the system half of the toolset failed; see above"
    fi
    if [ "${DRY_RUN}" -eq 1 ]; then
        say "would run: ${TOOLSET_INSTALL} --user"
    else
        bash "${TOOLSET_INSTALL}" --user \
            || warn "some toolset steps failed (see above); the host still works without them"
        if ! bash "${TOOLSET_INSTALL}" --check >/dev/null 2>&1; then
            warn "some tools of the list are still missing (${TOOLSET_INSTALL} --check lists them).
      The system packages need root once:  sudo bash ${TOOLSET_INSTALL} --system
      (or re-run install.sh with --system-deps)."
        fi
    fi
fi

# ---------------------------------------------------------------------------
# 6. systemd user service
# ---------------------------------------------------------------------------
step 6/6 "systemd user service"
# The default state directory is not written into the unit: the host resolves
# it itself, and only then moves a legacy ~/.cowork or ~/.agents state into it
# (an explicit path is used as given and never migrated into).
#
# A path given here can hold spaces and characters special to systemd or to
# sed. It is quoted for ExecStart (backslash, double quote, and the "%" and
# "$" that systemd expands are escaped), then escaped for the sed replacement.
systemd_quote() {
    local v="$1"
    v="${v//\\/\\\\}"
    v="${v//\"/\\\"}"
    v="${v//%/%%}"
    v="${v//\$/\$\$}"
    printf '"%s"' "${v}"
}
sed_replacement_escape() {
    printf '%s' "$1" | sed -e 's/[\\&|]/\\&/g'
}
if [ "${AGENTS_HOME}" = "${DEFAULT_STATE_DIR}" ]; then
    WORKSPACE_ARG=""
else
    case "${AGENTS_HOME}" in
        *$'\n'*) die "the state directory must not contain a newline: ${AGENTS_HOME}" ;;
    esac
    WORKSPACE_ARG="--workspace $(systemd_quote "${AGENTS_HOME}") "
fi
WORKSPACE_ARG_SED="$(sed_replacement_escape "${WORKSPACE_ARG}")"
# Native: the fence for agent commands, and the toolset on PATH (~/venv first,
# so a plain python3 sees the libraries; ~/.local/bin for uv tools, npx and
# playwright-mcp). One line: systemd takes several assignments per line.
if [ "${MODE}" = native ]; then
    NATIVE_ENV='Environment=AGENTS_LOCAL_ISOLATION='"${ISOLATION}"' "PATH=%h/venv/bin:%h/.local/bin:%h/.local/node/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"'
else
    NATIVE_ENV='# docker mode: agent commands run in the image, which carries the toolset'
fi
UNIT_BODY="$(sed \
    -e "s|@NATIVE_ENV@|${NATIVE_ENV}|g" \
    -e "s|@EXEC@|${LAUNCHER}|g" \
    -e "s|@WORKSPACE_ARG@|${WORKSPACE_ARG_SED}|g" \
    -e "s|@IMAGE@|${IMAGE_TAG}|g" \
    -e "s|@SANDBOX_KIND@|${SANDBOX_KIND}|g" \
    -- "${UNIT_TEMPLATE}")"
write_file "${UNIT_PATH}" 0644 "${UNIT_BODY}"

if [ "${DO_SERVICE}" -eq 0 ]; then
    say "systemd not touched (--no-service); the unit file is in place"
else
    run systemctl --user daemon-reload
    if [ "${DRY_RUN}" -eq 0 ] && systemctl --user is-enabled --quiet "${UNIT_NAME}" 2>/dev/null; then
        say "already enabled: ${UNIT_NAME}"
    else
        run systemctl --user enable "${UNIT_NAME}"
    fi
    if [ "${DO_START}" -eq 0 ]; then
        say "not started (--no-start)"
    elif [ "${DRY_RUN}" -eq 0 ] && systemctl --user is-active --quiet "${UNIT_NAME}" 2>/dev/null; then
        say "already running — restarting to pick up this install"
        run systemctl --user restart "${UNIT_NAME}"
    else
        run systemctl --user start "${UNIT_NAME}"
    fi
    # Boot without a login: a user manager only starts at boot when lingering is
    # on. Without it the service starts at the first login and not before.
    LINGER="$(loginctl show-user "${USER:-$(id -un)}" -p Linger --value 2>/dev/null || true)"
    if [ "${LINGER}" = "yes" ]; then
        say "linger: on (the service starts at boot, no login needed)"
    elif [ "${ENABLE_LINGER}" -eq 1 ]; then
        run loginctl enable-linger "${USER:-$(id -un)}"
    else
        say "linger: off. The service starts at your first login, not at boot."
        say "  To start it at boot:  loginctl enable-linger ${USER:-$(id -un)}   (or re-run with --enable-linger)"
    fi
fi

# ---------------------------------------------------------------------------
printf '\nAgents is installed.\n\n'
printf '  state:    %s\n' "${AGENTS_HOME}"
printf '  launcher: %s\n' "${LAUNCHER}"
printf '  mode:     %s\n' "${MODE}"
if [ "${MODE}" = docker ]; then
    printf '  image:    %s\n' "${IMAGE_TAG}"
fi
printf '  service:  %s\n\n' "${UNIT_PATH}"
# A reinstall on a paired machine must not tell the user to pair again: the
# pairing survives (it is migrated, never replaced). `status` only reads.
if [ "${DRY_RUN}" -eq 0 ] && "${LAUNCHER}" status 2>/dev/null | grep -Eq '^ *Paired: +yes'; then
  printf 'Already paired: the app reconnects by itself, no code needed.\n\n'
else
  printf 'Pair your phone once:\n\n    %s connect\n\n' "${LAUNCHER}"
fi
printf 'Then it runs by itself. Status:  systemctl --user status %s\n\n' "${UNIT_NAME}"
