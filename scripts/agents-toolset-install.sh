#!/usr/bin/env bash
# Install the agent toolset (agents/toolset.toml) on THIS machine (CHAT-282).
#
# The native install mode uses it; scripts/install.sh calls it. Two halves,
# because a native agent never has root:
#
#   --system   as root. The apt packages of the list (alternatives resolved
#              with apt-cache), then typst and pandoc as pinned, SHA-256
#              checked binaries in /usr/local/bin (root-owned, so the agent
#              cannot swap them). --mode docker gives the docker list (for an
#              image build step).
#   --user     as the agent user, never root. Same layout as the Cloud
#              Computer box (chuk-box-agent-tools): uv in ~/.local/bin, the
#              uv tools, ~/venv with the Python libraries, Node.js in
#              ~/.local/node (npm prefix ~/.local), @playwright/mcp, and the
#              Playwright Chromium in ~/.cache/ms-playwright.
#   --check    change nothing; list what is missing. Exit 1 when something is.
#
# Every step of --user is best effort: a failed step is logged and the next
# one runs. The exit code is the number of failed steps. When all steps pass,
# ~/.config/chuk-agents/toolset-version gets the version of the list.
# Idempotent: a second run skips what is already at the pinned version.

set -euo pipefail
umask 022

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TOOLSET_PY="${SCRIPT_DIR}/agents-toolset.py"
PART=""
MODE="native"
DRY_RUN=0

usage() {
    cat <<'EOF'
Usage: agents-toolset-install.sh --system|--user|--check [--mode native|docker] [--dry-run]

  --system    apt packages + pinned typst/pandoc (run as root)
  --user      user-space tools: uv tools, ~/venv, Node.js, @playwright/mcp,
              Chromium (run as the agent user, never root)
  --check     list what is missing, change nothing
  --mode M    which list (default native)
  --dry-run   print the plan, change nothing
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --system) PART=system; shift ;;
        --user) PART=user; shift ;;
        --check) PART=check; shift ;;
        --mode) MODE="${2:?--mode needs a value}"; shift 2 ;;
        --mode=*) MODE="${1#*=}"; shift ;;
        --dry-run) DRY_RUN=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'agents-toolset-install.sh: unknown option %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
done
[ -n "${PART}" ] || { usage >&2; exit 2; }
case "${MODE}" in native|docker) ;; *) echo "--mode must be native or docker" >&2; exit 2 ;; esac

say() { printf '  toolset: %s\n' "$*"; }
run() {
    if [ "${DRY_RUN}" -eq 1 ]; then
        printf '  would run: %s\n' "$*"
        return 0
    fi
    "$@"
}

PY="$(command -v python3 || true)"
[ -n "${PY}" ] || { echo "agents-toolset-install.sh: python3 is needed" >&2; exit 2; }
ts() { "${PY}" "${TOOLSET_PY}" "$@"; }
VERSION="$(ts version)"

# ---------------------------------------------------------------- system
pinned_binary() {
    # pinned_binary NAME VERSION URL SHA256 MEMBER VERSION_REGEX
    local name="$1" version="$2" url="$3" sha="$4" member="$5" want="$6" work
    if /usr/local/bin/"${name}" --version 2>/dev/null | head -n 1 | grep -Eq "${want}"; then
        say "${name} ${version} is installed"
        return 0
    fi
    if [ "${DRY_RUN}" -eq 1 ]; then
        printf '  would install: %s %s from %s (sha256 %s)\n' "${name}" "${version}" "${url}" "${sha}"
        return 0
    fi
    work="$(mktemp -d)"
    curl -fsSL --retry 3 -o "${work}/pkg" "${url}"
    if ! printf '%s  %s\n' "${sha}" "${work}/pkg" | sha256sum -c --quiet -; then
        rm -rf -- "${work}"
        echo "SHA-256 mismatch for ${name}; nothing installed" >&2
        return 1
    fi
    tar -xf "${work}/pkg" -C "${work}" "${member}"
    install -m 0755 -o root -g root "${work}/${member}" "/usr/local/bin/.${name}.new"
    mv -f "/usr/local/bin/.${name}.new" "/usr/local/bin/${name}"
    rm -rf -- "${work}"
    say "installed ${name} ${version}"
}

system_part() {
    if [ "${DRY_RUN}" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
        echo "agents-toolset-install.sh --system must run as root" >&2
        exit 2
    fi
    command -v apt-get >/dev/null 2>&1 || { echo "--system needs apt-get (Debian or Ubuntu)" >&2; exit 2; }
    export DEBIAN_FRONTEND=noninteractive
    run apt-get update -q -o DPkg::Lock::Timeout=600
    local pkgs
    if [ "${DRY_RUN}" -eq 1 ]; then
        mapfile -t pkgs < <(ts apt --mode "${MODE}")
    else
        mapfile -t pkgs < <(ts apt --mode "${MODE}" --resolve)
    fi
    say "${#pkgs[@]} apt packages (toolset ${VERSION}, mode ${MODE})"
    run apt-get install -y -q -o DPkg::Lock::Timeout=600 --no-install-recommends -- "${pkgs[@]}"
    if [ "$(uname -m)" != x86_64 ]; then
        say "no pinned typst/pandoc build for $(uname -m); skipped"
        return 0
    fi
    local tv pv
    tv="$(ts pin typst)"
    pv="$(ts pin pandoc)"
    pinned_binary typst "${tv}" \
        "https://github.com/typst/typst/releases/download/v${tv}/typst-x86_64-unknown-linux-musl.tar.xz" \
        "$(ts pin typst_sha256_x86_64)" typst-x86_64-unknown-linux-musl/typst "^typst ${tv//./\\.} "
    pinned_binary pandoc "${pv}" \
        "https://github.com/jgm/pandoc/releases/download/${pv}/pandoc-${pv}-linux-amd64.tar.gz" \
        "$(ts pin pandoc_sha256_amd64)" "pandoc-${pv}/bin/pandoc" "^pandoc ${pv//./\\.}\$"
}

# ------------------------------------------------------------------ user
FAILED=0
step() {
    local name="$1"
    shift
    if "$@"; then
        say "${name}: ok"
    else
        say "${name}: FAILED; continuing"
        FAILED=$((FAILED + 1))
    fi
}

install_uv() {
    command -v uv >/dev/null 2>&1 && return 0
    run bash -c 'curl -fsSL --retry 3 https://astral.sh/uv/install.sh | env UV_NO_MODIFY_PATH=1 sh'
    [ "${DRY_RUN}" -eq 1 ] || command -v uv >/dev/null 2>&1
}

uv_tools() {
    local rc=0 tool
    while IFS= read -r tool; do
        run uv tool install --quiet "${tool}" || rc=1
    done < <(ts uv-tools --mode native)
    return "${rc}"
}

python_venv() {
    local py
    py="$(ts pin python)"
    if [ ! -x "${HOME}/venv/bin/python" ]; then
        run uv venv --quiet --python "${py}" "${HOME}/venv" || return 1
    fi
    local libs
    mapfile -t libs < <(ts pip --mode native)
    run uv pip install --quiet --python "${HOME}/venv/bin/python" "${libs[@]}"
}

node_runtime() {
    local major arch version name work
    major="$(ts pin node_major)"
    if "${HOME}/.local/node/bin/node" --version 2>/dev/null | grep -q "^v${major}\."; then
        return 0
    fi
    case "$(uname -m)" in
        x86_64) arch=x64 ;;
        aarch64) arch=arm64 ;;
        *) say "no Node.js build for $(uname -m)"; return 1 ;;
    esac
    if [ "${DRY_RUN}" -eq 1 ]; then
        printf '  would install: Node.js v%s.x into %s/.local/node\n' "${major}" "${HOME}"
        return 0
    fi
    version="$(curl -fsSL --retry 3 https://nodejs.org/dist/index.json | "${PY}" -c '
import json, sys
major = sys.argv[1]
print(next(r["version"] for r in json.load(sys.stdin) if r["version"].startswith("v" + major + ".")))' "${major}")" \
        || return 1
    [[ "${version}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
    name="node-${version}-linux-${arch}.tar.xz"
    work="$(mktemp -d)"
    if ! (
        cd "${work}" \
            && curl -fsSL --retry 3 -o "${name}" "https://nodejs.org/dist/${version}/${name}" \
            && curl -fsSL --retry 3 -o SHASUMS256.txt "https://nodejs.org/dist/${version}/SHASUMS256.txt" \
            && grep "  ${name}\$" SHASUMS256.txt | sha256sum -c --quiet - \
            && rm -rf "${HOME}/.local/node.new" \
            && mkdir -p "${HOME}/.local/node.new" \
            && tar -xJf "${name}" --strip-components=1 -C "${HOME}/.local/node.new"
    ); then
        rm -rf -- "${work}"
        return 1
    fi
    rm -rf -- "${work}" "${HOME}/.local/node"
    mv "${HOME}/.local/node.new" "${HOME}/.local/node" || return 1
    local b
    for b in node npm npx corepack; do
        [ -e "${HOME}/.local/node/bin/${b}" ] && ln -sfn "${HOME}/.local/node/bin/${b}" "${HOME}/.local/bin/${b}"
    done
    "${HOME}/.local/bin/npm" config set prefix "${HOME}/.local" >/dev/null
}

npm_globals() {
    local pkg rc=0 want
    want="$(ts pin playwright_mcp)"
    if playwright-mcp --version 2>/dev/null | grep -qF "${want}"; then
        return 0
    fi
    while IFS= read -r pkg; do
        run npm install -g --silent "${pkg}" || rc=1
    done < <(ts npm --mode native)
    return "${rc}"
}

# No --with-deps: that needs root. The --system step installed the libraries.
chromium() { run playwright install chromium; }

user_part() {
    if [ "$(id -u)" -eq 0 ]; then
        echo "agents-toolset-install.sh --user must not run as root" >&2
        exit 2
    fi
    export PATH="${HOME}/.local/bin:${HOME}/.local/node/bin:${PATH}"
    export TMPDIR="${TMPDIR:-${HOME}/.tmp}"
    run mkdir -p "${HOME}/.local/bin" "${TMPDIR}"
    say "user tools for $(id -un) (toolset ${VERSION})"
    step uv install_uv
    step uv-tools uv_tools
    step venv python_venv
    step node node_runtime
    step npm npm_globals
    step chromium chromium
    if [ "${FAILED}" -eq 0 ]; then
        if [ "${DRY_RUN}" -eq 1 ]; then
            printf '  would write: %s\n' "${HOME}/.config/chuk-agents/toolset-version"
        else
            mkdir -p "${HOME}/.config/chuk-agents"
            printf '%s\n' "${VERSION}" > "${HOME}/.config/chuk-agents/toolset-version"
        fi
    fi
    say "done, ${FAILED} failed step(s)"
    return "${FAILED}"
}

# ----------------------------------------------------------------- check
check_part() {
    local missing=0 name
    export PATH="${HOME}/venv/bin:${HOME}/.local/bin:${HOME}/.local/node/bin:${PATH}"
    if command -v dpkg-query >/dev/null 2>&1; then
        while IFS= read -r name; do
            local alt ok=0
            IFS='|' read -r -a alts <<<"${name}"
            for alt in "${alts[@]}"; do
                dpkg-query -W -f='${Status}' "${alt}" 2>/dev/null | grep -q 'install ok installed' && { ok=1; break; }
            done
            [ "${ok}" -eq 1 ] || { printf 'missing apt: %s\n' "${name}"; missing=$((missing + 1)); }
        done < <(ts apt --mode "${MODE}")
    fi
    for name in typst pandoc python3 uv node npx playwright-mcp yt-dlp gallery-dl markitdown playwright; do
        command -v "${name}" >/dev/null 2>&1 || { printf 'missing command: %s\n' "${name}"; missing=$((missing + 1)); }
    done
    local have
    have="$(cat "${HOME}/.config/chuk-agents/toolset-version" 2>/dev/null || true)"
    if [ "${have}" != "${VERSION}" ]; then
        printf 'toolset version: installed %s, list %s\n' "${have:-none}" "${VERSION}"
    fi
    [ "${missing}" -eq 0 ]
}

case "${PART}" in
    system) system_part ;;
    user) user_part ;;
    check) check_part ;;
esac
