"""The A/B layout of an installed host (CHAT-263, docs/agents/HOST_UPDATES.md).

::

    <root>/                       the state directory ($AGENTS_HOME)
      releases/<version>/         one verified release, with its own .venv
        release.json(.sig)        the signed manifest it came from
        .complete                 written last: only a complete dir counts
      releases/legacy-<time>/     the bootstrap's source tree, moved here once
      current -> releases/<v>     switched atomically (symlink + rename)
      src -> current              the launcher's path; unchanged since 2026-11
      update/                     trial, previous, state.json, lock, downloads

The launcher (``~/.local/bin/agents-host``, written by scripts/install.sh)
runs ``<root>/src/agents/host/.venv/bin/agents-host``, so it follows
``current``. It also carries the crash guard: while ``update/trial`` exists
it counts starts in ``update/trial_starts``, and on the fourth start it
points ``current`` back at ``update/previous`` by itself. That covers a new
release that cannot even import; the health check in
:mod:`.service` covers one that starts but does not work.
"""

from __future__ import annotations

import fcntl
import os
import shutil
import subprocess
import time
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Iterator, Sequence

from .release import (
    Manifest,
    ReleaseError,
    UNRELEASED,
    Version,
    parse_manifest,
    safe_extract,
    tree_digest,
)

RELEASE_MANIFEST = "release.json"
RELEASE_SIGNATURE = "release.json.sig"
COMPLETE_MARKER = ".complete"
GUARD_MARKER = "# chuk-update-guard v1"
#: Starts of a trial release before the launcher gives up on it.
GUARD_MAX_STARTS = 3
#: Hash-pinned build backends inside the release (signed with it).
BUILD_REQUIREMENTS = "agents/host/build-requirements.txt"
#: The only variables uv sees: no user uv.toml, no index override.
ENV_KEEP = (
    "PATH", "HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "TMPDIR",
    "XDG_CACHE_HOME", "UV_CACHE_DIR", "UV_PYTHON_INSTALL_DIR",
    "SSL_CERT_FILE", "SSL_CERT_DIR",
    "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY", "https_proxy", "http_proxy", "no_proxy",
)

Runner = Callable[[Sequence[str], dict], None]


class UpdateBusy(ReleaseError):
    """Another update (the service or ``agents-host update``) holds the lock."""


@dataclass(frozen=True)
class Layout:
    root: Path

    @property
    def releases(self) -> Path:
        return self.root / "releases"

    @property
    def current(self) -> Path:
        return self.root / "current"

    @property
    def src(self) -> Path:
        return self.root / "src"

    @property
    def update_dir(self) -> Path:
        return self.root / "update"

    @property
    def downloads(self) -> Path:
        return self.update_dir / "downloads"


@dataclass(frozen=True)
class Running:
    """What this process runs. ``mode``: ``release`` (a signed release of the
    A/B layout), ``legacy`` (a bootstrap source tree, updatable) or ``dev``
    (a developer checkout: never updated by itself)."""

    mode: str
    layout: Layout | None
    version: Version
    git_sha: str


def detect_running(module_file: str | Path) -> Running:
    path = Path(module_file).resolve()
    for parent in path.parents:
        if parent.parent.name == "releases" and (parent / "agents" / "host").is_dir():
            version, sha = UNRELEASED, ""
            try:
                manifest = parse_manifest((parent / RELEASE_MANIFEST).read_bytes())
                version, sha = manifest.version, manifest.git_sha
            except (OSError, ReleaseError):
                pass
            return Running("release", Layout(parent.parent.parent), version, sha)
        if (
            parent.name == "src"
            and (parent / "agents" / "host" / "pyproject.toml").is_file()
            and (parent / "scripts" / "install.sh").is_file()
        ):
            return Running("legacy", Layout(parent.parent), UNRELEASED, "")
    return Running("dev", None, UNRELEASED, "")


def _default_runner(argv: Sequence[str], env: dict) -> None:
    proc = subprocess.run(
        list(argv), env=env, capture_output=True, text=True, timeout=1800, stdin=subprocess.DEVNULL
    )
    if proc.returncode != 0:
        tail = (proc.stderr or proc.stdout or "").strip()[-400:]
        raise ReleaseError(f"{Path(argv[0]).name} failed ({proc.returncode}): {tail}")


def find_uv() -> str | None:
    found = shutil.which("uv")
    if found:
        return found
    local = Path.home() / ".local" / "bin" / "uv"
    return str(local) if local.is_file() else None


def _atomic_write(path: Path, data: bytes, mode: int = 0o600) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    with open(tmp, "wb") as fh:
        fh.write(data)
    os.chmod(tmp, mode)
    os.replace(tmp, path)


class Installer:
    def __init__(
        self,
        layout: Layout,
        *,
        run: Runner = _default_runner,
        uv: str | None = None,
        log: Callable[[str], None] = lambda _m: None,
        clock: Callable[[], float] = time.time,
    ) -> None:
        self.layout = layout
        self._run = run
        self._uv = uv
        self._log = log
        self._clock = clock

    # -- lock --------------------------------------------------------------

    @contextmanager
    def lock(self) -> Iterator[None]:
        self.layout.update_dir.mkdir(parents=True, exist_ok=True)
        fd = os.open(self.layout.update_dir / "lock", os.O_RDWR | os.O_CREAT, 0o600)
        try:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise UpdateBusy("another update is running") from None
            yield
        finally:
            os.close(fd)

    # -- releases ------------------------------------------------------------

    def release_dir(self, version: Version | str) -> Path:
        return self.layout.releases / str(version)

    def is_complete(self, version: Version | str) -> bool:
        return (self.release_dir(version) / COMPLETE_MARKER).is_file()

    def install(self, manifest: Manifest, signature: bytes, tarball: Path) -> Path:
        """Unpack a VERIFIED release into ``releases/<version>`` and build its
        environment there (its final path: the editable installs record it).
        Does not switch. Idempotent: a complete release is left alone."""
        target = self.release_dir(manifest.version)
        if self.is_complete(manifest.version):
            try:
                # A complete dir is trusted only while it still is the
                # signed tree (plus its own .venv).
                self._check_tree(manifest, target)
                return target
            except ReleaseError:
                self._log(f"update: release {manifest.version} on disk changed; unpacking again")
        if target.is_symlink() or target.is_file():
            target.unlink()
        elif target.exists():
            shutil.rmtree(target)
        self.layout.releases.mkdir(parents=True, exist_ok=True)
        target.mkdir()
        safe_extract(tarball, target)
        self._check_tree(manifest, target)
        _atomic_write(target / RELEASE_MANIFEST, manifest.raw, 0o644)
        _atomic_write(target / RELEASE_SIGNATURE, signature, 0o644)
        self._build_env(target)
        _atomic_write(target / COMPLETE_MARKER, f"{manifest.version}\n".encode(), 0o644)
        self._log(f"update: release {manifest.version} is ready in {target}")
        return target

    @staticmethod
    def _check_tree(manifest: Manifest, target: Path) -> None:
        """The unpacked files once more against the signed tree hash."""
        import hashlib

        entries = []
        own = {RELEASE_MANIFEST, RELEASE_SIGNATURE, COMPLETE_MARKER}
        for path in sorted(target.rglob("*")):
            rel = path.relative_to(target).as_posix()
            if rel in own or "/.venv/" in f"/{rel}/" or "/__pycache__/" in f"/{rel}/":
                continue
            if path.is_symlink():
                raise ReleaseError("a link appeared in the unpacked release")
            if path.is_file():
                sha = hashlib.sha256(path.read_bytes()).hexdigest()
                entries.append((rel, bool(path.stat().st_mode & 0o111), sha))
        if tree_digest(entries) != manifest.tree_sha256:
            raise ReleaseError("the unpacked release does not match the signed tree")

    @staticmethod
    def _env() -> dict:
        env = {k: v for k, v in os.environ.items() if k in ENV_KEEP}
        env["UV_NO_CONFIG"] = "1"
        return env

    def _build_env(self, target: Path) -> None:
        uv = self._uv or find_uv()
        if not uv:
            raise ReleaseError("uv is not installed; the release environment cannot be built")
        env = self._env()
        build_reqs = target / BUILD_REQUIREMENTS
        if not build_reqs.is_file():
            raise ReleaseError("the release has no pinned build requirements")
        projects = [target / "agents" / "host"]
        previous = self.current_target()
        if previous is not None and (previous / "agents" / "memory" / ".venv").is_dir():
            if (target / "agents" / "memory" / "pyproject.toml").is_file():
                projects.append(target / "agents" / "memory")
        for project in projects:
            venv = project / ".venv"
            # The build backends first, hash-pinned; then the frozen lockfile
            # (wheel hashes checked by uv) with no isolated build env, so no
            # build dependency is fetched unpinned. --inexact keeps the
            # backends in the venv while the local packages are built.
            self._run([uv, "venv", "--quiet", str(venv)], env)
            self._run(
                [uv, "pip", "install", "--quiet", "--python", str(venv / "bin" / "python"),
                 "--require-hashes", "-r", str(build_reqs)],
                env,
            )
            self._run(
                [uv, "sync", "--quiet", "--frozen", "--inexact", "--no-build-isolation",
                 "--project", str(project)],
                env,
            )
        launcher = target / "agents" / "host" / ".venv" / "bin" / "agents-host"
        # Smoke test: the new code imports and parses its command line.
        self._run([str(launcher), "--help"], env)

    # -- current / switch ------------------------------------------------------

    def current_target(self) -> Path | None:
        cur = self.layout.current
        if cur.is_symlink():
            try:
                return cur.resolve(strict=True)
            except OSError:
                return None
        if self.layout.src.is_dir() and not self.layout.src.is_symlink():
            return self.layout.src
        return None

    def _set_current(self, target: Path) -> None:
        rel = os.path.relpath(target, self.layout.root)
        tmp = self.layout.root / f".current.{os.getpid()}.tmp"
        if tmp.is_symlink() or tmp.exists():
            tmp.unlink()
        os.symlink(rel, tmp)
        os.replace(tmp, self.layout.current)

    def migrate_legacy(self) -> None:
        """A bootstrap tree at ``src`` becomes ``releases/legacy-<time>``, and
        ``src`` a link to ``current``. Its environment keeps working: the
        paths in it go through ``src``, which still leads to it until the
        switch."""
        src = self.layout.src
        if src.is_symlink():
            return
        self.layout.releases.mkdir(parents=True, exist_ok=True)
        if src.is_dir():
            legacy = self.layout.releases / f"legacy-{int(self._clock())}"
            os.rename(src, legacy)
            (legacy / COMPLETE_MARKER).write_text("legacy\n", encoding="utf-8")
            self._set_current(legacy)
        os.symlink("current", src)
        self._log("update: moved the source tree into the release layout")

    def switch(self, version: Version | str) -> None:
        """Point ``current`` at a complete release and arm the trial. Run it
        with the host stopped: the next start is the new version."""
        if not self.is_complete(version):
            raise ReleaseError(f"release {version} is not complete")
        self.migrate_legacy()
        previous = self.current_target()
        upd = self.layout.update_dir
        upd.mkdir(parents=True, exist_ok=True)
        if previous is not None:
            rel = os.path.relpath(previous, self.layout.root)
            _atomic_write(upd / "previous", f"{rel}\n".encode())
        for name in ("trial_starts", "guard_rolled_back"):
            (upd / name).unlink(missing_ok=True)
        _atomic_write(upd / "trial", f"{version}\n".encode())
        self._set_current(self.release_dir(version))
        self._log(f"update: switched to {version} (trial)")

    def trial(self) -> str | None:
        try:
            return (self.layout.update_dir / "trial").read_text(encoding="utf-8").strip() or None
        except OSError:
            return None

    def take_guard_rollback(self) -> str | None:
        """The version the launcher gave up on, once."""
        path = self.layout.update_dir / "guard_rolled_back"
        try:
            version = path.read_text(encoding="utf-8").strip()
        except OSError:
            return None
        path.unlink(missing_ok=True)
        return version or None

    def clear_trial(self) -> None:
        for name in ("trial", "trial_starts"):
            (self.layout.update_dir / name).unlink(missing_ok=True)

    def commit(self) -> None:
        self.clear_trial()
        self.gc()

    def rollback(self) -> bool:
        """``current`` back to ``update/previous``. False when there is none."""
        try:
            rel = (self.layout.update_dir / "previous").read_text(encoding="utf-8").strip()
        except OSError:
            rel = ""
        target = (self.layout.root / rel).resolve() if rel else None
        self.clear_trial()
        if target is None or self.layout.releases.resolve() not in target.parents:
            return False
        if not (target / COMPLETE_MARKER).is_file():
            return False
        self._set_current(target)
        self._log(f"update: rolled back to {target.name}")
        return True

    def gc(self) -> None:
        """Keep ``current`` and ``previous``; remove every other release."""
        keep: set[Path] = set()
        cur = self.current_target()
        if cur is not None:
            keep.add(cur)
        try:
            rel = (self.layout.update_dir / "previous").read_text(encoding="utf-8").strip()
            if rel:
                keep.add((self.layout.root / rel).resolve())
        except OSError:
            pass
        if not self.layout.releases.is_dir():
            return
        for child in self.layout.releases.iterdir():
            if child.resolve() in keep or child.is_symlink():
                continue
            shutil.rmtree(child, ignore_errors=True)
        shutil.rmtree(self.layout.downloads, ignore_errors=True)


# -- launcher guard ------------------------------------------------------------


def render_launcher(agents_home: str, venv_bin: str) -> str:
    """The launcher body. scripts/install.sh writes the same text
    (test_host_updates checks both). Paths are shell-quoted."""
    import shlex

    h = shlex.quote(agents_home)
    v = shlex.quote(venv_bin)
    return f"""#!/usr/bin/env bash
# Generated by agents install.sh — edit the checkout, not this file.
set -euo pipefail
{GUARD_MARKER}: a new host release that fails to start {GUARD_MAX_STARTS} times
# goes back to the previous one (docs/agents/HOST_UPDATES.md).
H={h}
U="$H/update"
if [ -f "$U/trial" ] && [ -f "$U/previous" ]; then
    n="$(cat "$U/trial_starts" 2>/dev/null || true)"
    case "$n" in ''|*[!0-9]*) n=0 ;; esac
    n=$((n + 1))
    printf '%s\\n' "$n" > "$U/trial_starts"
    if [ "$n" -gt {GUARD_MAX_STARTS} ]; then
        ln -sfn "$(head -n 1 "$U/previous")" "$H/.current.guard"
        mv -fT "$H/.current.guard" "$H/current"
        mv -f "$U/trial" "$U/guard_rolled_back"
        rm -f "$U/trial_starts"
    fi
fi
exec {v} "$@"\n"""[:-1]


def ensure_launcher_guard(launcher: Path, agents_home: Path, log: Callable[[str], None]) -> bool:
    """Add the crash guard to a launcher from an older install.sh. Only a
    launcher this project generated is touched. True when it was rewritten."""
    try:
        body = launcher.read_text(encoding="utf-8")
    except OSError:
        return False
    if GUARD_MARKER in body or "# Generated by agents install.sh" not in body:
        return False
    exec_lines = [ln for ln in body.splitlines() if ln.startswith('exec "') and ln.endswith('" "$@"')]
    if len(exec_lines) != 1:
        return False
    venv_bin = exec_lines[0][len('exec "'):-len('" "$@"')]
    if '"' in venv_bin or "$" in venv_bin or "`" in venv_bin:
        return False
    _atomic_write(launcher, (render_launcher(str(agents_home), venv_bin) + "\n").encode(), 0o755)
    log(f"update: added the start guard to {launcher}")
    return True
