"""Bubblewrap isolation for the local backend (research item 37).

The local backend runs commands as the host user, with the host's files and
network. When ``bwrap`` is installed it can do better: each command runs in a
mount namespace where the whole file system is read-only except the agent's
workspace, its private ``/tmp`` and its session directory; the PID namespace
is private; and with the ``network`` permission off the network namespace is
empty too.

It is a policy, not a default: :func:`resolve_isolation` reads
``AGENTS_LOCAL_ISOLATION`` (``none`` default, ``bwrap``, ``auto``).

**What a command sees (CHAT-290).** ``/`` is read-only, but the host's own
state is hidden, deny by default: the whole home directory, the runtime
directory and every path of :func:`default_hidden_paths` (the state home with
the device key, ``account.json``, ``secrets.enc``, ``paired.json`` and the
databases; the config directory) are covered by a tmpfs. Bound back on top:
the agent's own persistent home (``agent_home``, writable, mounted at
``$HOME``), the shared tool folders (:data:`HOME_TOOL_DIRS`, read-only: the
host runs programs from them outside the fence, so a writable tool folder
would be an escape), the session directory and the workspace.

**Lifetime (CHAT-290).** ``LocalEnvironment`` keeps one long-lived bwrap per
environment (:mod:`.bwrap_keeper`), so background jobs and the tmux terminal
live as long as the environment, as in the docker box. The one-shot argv of
:func:`wrap_argv` remains for an escalated call and as the fallback.

``bwrap`` also sets ``no_new_privs``, so ``sudo`` never works inside.

The probe (:func:`bwrap_usable`) runs ``bwrap ... -- true`` once per process,
with a 5 s timeout, and caches the answer. Some kernels forbid unprivileged
user namespaces; then the probe fails and the backend falls back to a plain
local run with one warning in the log.
"""

from __future__ import annotations

import logging
import os
import shutil
import subprocess
import threading
from collections.abc import Iterable, Mapping, Sequence

logger = logging.getLogger("agents.sandbox.bwrap")

#: Env var with the local isolation mode.
ISOLATION_ENV_VAR = "AGENTS_LOCAL_ISOLATION"
ISOLATION_NONE = "none"
ISOLATION_BWRAP = "bwrap"
#: ``bwrap`` when the probe passes, else ``none`` (no warning: it was optional).
ISOLATION_AUTO = "auto"
ISOLATION_MODES = (ISOLATION_NONE, ISOLATION_BWRAP, ISOLATION_AUTO)

PROBE_TIMEOUT_S = 5.0

#: Extra paths to hide from commands (``os.pathsep`` separated).
HIDE_ENV_VAR = "AGENTS_SANDBOX_HIDE"

#: Tool folders under ``$HOME`` that a command may read and run. They are
#: bound back READ-ONLY over the hidden home. The host itself runs programs
#: from them outside the fence (``agents-host`` in ``~/.local/bin``, ``npx``,
#: ``playwright-mcp``, the libraries in ``~/.local/apt``), so a writable tool
#: folder would let a command plant code that runs unfenced. The agent
#: installs into its own home instead (:func:`agent_home_env`). A symlinked
#: folder is skipped: it could point into the state directory.
HOME_TOOL_DIRS = (
    "venv",
    ".local/bin",
    ".local/apt",
    ".local/lib",
    ".local/node",
    ".local/share/uv",
    ".local/share/pipx",
    ".local/share/fonts",
    ".local/share/typst",
    ".cache/ms-playwright",
    ".nvm",
    ".npm-global",
    ".cargo/bin",
    ".rustup",
    ".deno",
    ".bun",
    ".fonts",
)

#: The agent's own installs, relative to its home (:func:`agent_home_env`).
AGENT_DIRNAME = ".agent"

#: Never hidden, whatever a setting says: covering one of these with a tmpfs
#: would break every command, not protect anything.
_NEVER_HIDE = frozenset(
    {"/", "/usr", "/bin", "/sbin", "/lib", "/lib32", "/lib64", "/etc", "/opt",
     "/var", "/proc", "/dev", "/sys", "/tmp", "/run", "/home", "/srv", "/mnt"}
)

_hide_lock = threading.Lock()
_registered_hidden: list[str] = []


def hide_path(path: str | os.PathLike[str]) -> None:
    """Hide ``path`` from every command of this process (the host calls it
    with its state home, which a ``--workspace`` flag can put anywhere)."""
    value = os.path.abspath(os.fspath(path))
    with _hide_lock:
        if value not in _registered_hidden:
            _registered_hidden.append(value)


def default_hidden_paths(environ: Mapping[str, str] | None = None) -> list[str]:
    """Every path a command must not see: ``$HOME``, ``$XDG_RUNTIME_DIR``, the
    state home and config of this product wherever the environment moved them,
    :data:`HIDE_ENV_VAR` and what :func:`hide_path` registered. Paths only;
    :func:`wrap_argv` skips the ones that do not exist."""
    env = os.environ if environ is None else environ
    home = (env.get("HOME") or "").strip() or os.path.expanduser("~")
    out: list[str] = []

    def add(value: str | None) -> None:
        if value and value.strip():
            out.append(os.path.abspath(os.path.expanduser(value.strip())))

    add(home)
    add(env.get("XDG_RUNTIME_DIR"))
    add(env.get("AGENTS_HOME"))
    add(env.get("COWORK_HOME"))  # rename: keep
    for var, default in (
        ("XDG_DATA_HOME", ".local/share"),
        ("XDG_CONFIG_HOME", ".config"),
        ("XDG_STATE_HOME", ".local/state"),
    ):
        base = (env.get(var) or "").strip() or os.path.join(home, default)
        add(os.path.join(base, "chuk-agents"))
    for part in (env.get(HIDE_ENV_VAR) or "").split(os.pathsep):
        add(part)
    with _hide_lock:
        out.extend(_registered_hidden)
    return out


def _hide_args(paths: Iterable[str]) -> list[str]:
    """``--tmpfs`` over each hidden directory, ``/dev/null`` over each hidden
    file. Shallow paths first, so a deeper one is not covered twice; a path
    inside one already hidden is skipped."""
    seen: list[str] = []
    for raw in sorted({os.path.abspath(p) for p in paths if p}, key=lambda p: (p.count(os.sep), p)):
        if raw in _NEVER_HIDE:
            continue
        if any(raw == s or raw.startswith(s.rstrip(os.sep) + os.sep) for s in seen):
            continue
        if os.path.isdir(raw):
            seen.append(raw)
        elif not os.path.lexists(raw):
            continue
    out: list[str] = []
    for path in seen:
        out += ["--tmpfs", path]
    # Files (a token file outside every hidden directory): /dev/null on top.
    for raw in sorted({os.path.abspath(p) for p in paths if p}):
        if raw in _NEVER_HIDE or os.path.isdir(raw) or not os.path.isfile(raw):
            continue
        if any(raw.startswith(s.rstrip(os.sep) + os.sep) for s in seen):
            continue
        out += ["--ro-bind", "/dev/null", raw]
    return out


def agent_home_env(home: str, path: str | None = None) -> dict[str, str]:
    """The environment that sends the agent's own installs into its writable
    home (``<home>/.agent``), not into the read-only tool folders:

    * ``python3`` / ``uv pip install`` use ``~/.agent/venv``, a venv over the
      shared ``~/venv`` (its libraries come in through a ``.pth`` file);
    * ``uv tool install`` puts programs in ``~/.agent/bin``;
    * ``npm install -g`` uses ``~/.agent/npm``.

    Those directories come first on ``PATH``."""
    base = os.path.join(home, AGENT_DIRNAME)
    venv = os.path.join(base, "venv")
    prefix = os.pathsep.join(
        [os.path.join(base, "bin"), os.path.join(venv, "bin"), os.path.join(base, "npm", "bin")]
    )
    current = path if path is not None else (os.environ.get("PATH") or os.defpath)
    return {
        "PATH": f"{prefix}{os.pathsep}{current}" if current else prefix,
        "VIRTUAL_ENV": venv,
        "UV_TOOL_DIR": os.path.join(base, "uv-tools"),
        "UV_TOOL_BIN_DIR": os.path.join(base, "bin"),
        "NPM_CONFIG_PREFIX": os.path.join(base, "npm"),
        "PIP_DISABLE_PIP_VERSION_CHECK": "1",
    }


#: Runs inside the sandbox once per keeper start: creates the agent's venv
#: over the shared ``~/venv`` when it is missing. Best effort, quiet.
AGENT_HOME_SETUP = r"""
__a="$HOME/.agent"; __v="$__a/venv"
mkdir -p "$__a/bin" "$__a/npm" 2>/dev/null
if [ -x "$HOME/venv/bin/python" ] && [ ! -e "$__v/bin/python" ]; then
  if command -v uv >/dev/null 2>&1; then
    uv venv --quiet --python "$HOME/venv/bin/python" "$__v" >/dev/null 2>&1
  fi
  [ -e "$__v/bin/python" ] || "$HOME/venv/bin/python" -m venv --without-pip "$__v" >/dev/null 2>&1
  __sp="$("$HOME/venv/bin/python" -c 'import sysconfig; print(sysconfig.get_path("purelib"))' 2>/dev/null)"
  __tp="$("$__v/bin/python" -c 'import sysconfig; print(sysconfig.get_path("purelib"))' 2>/dev/null)"
  if [ -n "$__sp" ] && [ -n "$__tp" ] && [ -d "$__tp" ]; then
    printf '%s
' "$__sp" > "$__tp/_chuk_toolset.pth"
  fi
fi
true
"""

_probe_lock = threading.Lock()
_probe_result: bool | None = None
#: Why the last probe failed (bwrap's own stderr), ``""`` when it passed.
_probe_error = ""

#: A probe failure with this text comes from the service manager, not from
#: the kernel: systemd's ``ProtectKernelTunables=`` (and similar) put
#: read-only mounts over parts of ``/proc``; then a user namespace may not
#: mount a fresh ``/proc`` (CHAT-290, the cloud box).
_PROC_MOUNT_HINT = (
    " (a fresh /proc is refused when the service hides parts of /proc: remove "
    "ProtectKernelTunables=/ProtectProc=/ProcSubset= from the host's systemd unit)"
)


def resolve_isolation(mode: str | None = None) -> str:
    """Explicit mode > ``AGENTS_LOCAL_ISOLATION`` > ``none``. An unknown value
    is ``none``: a typo must not change how commands run."""
    value = (mode or os.environ.get(ISOLATION_ENV_VAR) or ISOLATION_NONE).strip().lower()
    return value if value in ISOLATION_MODES else ISOLATION_NONE


def bwrap_binary() -> str | None:
    return shutil.which("bwrap")


def probe_argv(binary: str) -> list[str]:
    """The probe: the same namespaces a real command gets, then ``true``."""
    return [
        binary,
        "--ro-bind", "/", "/",
        "--dev", "/dev",
        "--proc", "/proc",
        "--tmpfs", "/tmp",
        "--unshare-pid",
        "--unshare-ipc",
        "--die-with-parent",
        "--",
        "true",
    ]


def bwrap_usable(*, refresh: bool = False) -> bool:
    """True when ``bwrap`` is installed and can create its namespaces here.
    Probed once per process (5 s timeout) and cached."""
    global _probe_result, _probe_error
    with _probe_lock:
        if _probe_result is not None and not refresh:
            return _probe_result
        binary = bwrap_binary()
        ok = False
        cache = True
        error = "bwrap is not installed (no bwrap on PATH)"
        if binary:
            try:
                done = subprocess.run(
                    probe_argv(binary),
                    capture_output=True,
                    timeout=PROBE_TIMEOUT_S,
                    check=False,
                )
                ok = done.returncode == 0
                error = "" if ok else _stderr_text(done.stderr, done.returncode)
            except subprocess.TimeoutExpired:
                error = f"the probe did not finish in {PROBE_TIMEOUT_S:g} s"
                # A slow machine (the host starts under load), not a missing
                # feature: ask again next time instead of turning the fence
                # off for the life of the process.
                ok = False
                cache = False
            except OSError as exc:
                ok = False
                error = f"bwrap could not start: {exc}"
        _probe_error = error
        if cache:
            _probe_result = ok
        return ok


def _stderr_text(raw: bytes | str | None, rc: int) -> str:
    text = raw.decode("utf-8", "replace") if isinstance(raw, bytes) else (raw or "")
    text = " ".join(text.split())[:500] or f"exit code {rc}, no message"
    if "mount proc" in text:
        text += _PROC_MOUNT_HINT
    return text


def probe_error() -> str:
    """Why bwrap cannot run here: bwrap's own message from the last probe
    (with a hint when it is the systemd /proc case). ``""`` after a pass."""
    with _probe_lock:
        return _probe_error


def reset_probe() -> None:
    """Forget the cached probe (tests)."""
    global _probe_result, _probe_error
    with _probe_lock:
        _probe_result = None
        _probe_error = ""


def wants_bwrap(mode: str | None = None) -> bool:
    """Should commands run under bwrap? Logs once when ``bwrap`` was asked
    for and cannot run."""
    resolved = resolve_isolation(mode)
    if resolved == ISOLATION_NONE:
        return False
    if bwrap_usable():
        return True
    if resolved == ISOLATION_BWRAP:
        _warn_once()
    return False


_warned = False


def _warn_once() -> None:
    global _warned
    if _warned:
        return
    _warned = True
    logger.warning(
        "%s=bwrap but bwrap is missing or cannot create namespaces here; "
        "local commands are REFUSED (set auto to run them WITHOUT isolation). "
        "bwrap said: %s",
        ISOLATION_ENV_VAR,
        probe_error() or "nothing",
    )


def wrap_argv(
    argv: list[str],
    *,
    binary: str,
    workspace: str,
    session_dir: str,
    private_tmp: str | None = None,
    read_only_workspace: bool = False,
    network: bool = True,
    cwd: str | None = None,
    hidden: Sequence[str] | None = None,
    home: str | None = None,
    agent_home: str | None = None,
    tool_dirs: Sequence[str] = HOME_TOOL_DIRS,
) -> list[str]:
    """``argv`` inside bwrap.

    * ``/`` read-only, fresh ``/dev`` and ``/proc``.
    * ``/tmp``: ``private_tmp`` bound over it (the same directory for every
      command of one environment, so a file written to ``/tmp`` is there next
      time), else a tmpfs.
    * ``hidden`` (default :func:`default_hidden_paths`) covered: a tmpfs over
      a directory, ``/dev/null`` over a file (CHAT-290).
    * ``agent_home`` bound writable at ``home`` (default ``$HOME``): the
      agent's own persistent home. The tool folders of ``home``
      (``tool_dirs``) bound back read-only on top of it.
    * ``session_dir`` (the snapshot) writable: the session must survive.
    * the workspace writable, or read-only with ``workspace_mount: ro``.
    * ``--unshare-net`` when the ``network`` permission is off.
    """
    out = [binary, "--ro-bind", "/", "/", "--dev", "/dev", "--proc", "/proc"]
    if private_tmp:
        out += ["--bind", private_tmp, "/tmp"]
    else:
        out += ["--tmpfs", "/tmp"]
    home = os.path.abspath(home or os.environ.get("HOME") or os.path.expanduser("~"))
    out += _hide_args(default_hidden_paths() if hidden is None else hidden)
    if agent_home:
        out += ["--bind", agent_home, home]
    for rel in tool_dirs:
        src = os.path.join(home, rel)
        if os.path.isdir(src) and not os.path.islink(src):
            out += ["--ro-bind", src, src]
    # After /tmp and the hidden paths: the session directory usually lives
    # under the host /tmp, or (the cloud box) under the hidden home.
    out += ["--bind", session_dir, session_dir]
    out += ["--ro-bind" if read_only_workspace else "--bind", workspace, workspace]
    out += ["--unshare-pid", "--unshare-ipc", "--die-with-parent"]
    if not network:
        out.append("--unshare-net")
    if cwd:
        out += ["--chdir", cwd]
    return [*out, "--", *argv]
