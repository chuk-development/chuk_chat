"""The owner's signing tool, its checks and its pinned install (CHAT-263,
docs/agents/HOST_UPDATES.md, "Signing PC").

Standard library only. Used by ``scripts/chuk-release`` and
``scripts/chuk-release-keygen``; both run only as the installed copy in
``~/.local/opt/chuk-release/`` and never import from a git checkout, so a
change pushed to GitHub cannot run on the signing PC by itself.
"""

from __future__ import annotations

import difflib
import hashlib
import json
import os
import re
import shutil
import subprocess
import time
from dataclasses import dataclass, field
from pathlib import Path

#: The files of an installed signer. All of them come from one checkout.
SIGNER_FILES = (
    ("scripts/chuk-release", "chuk-release"),
    ("scripts/chuk-release.lock", "chuk-release.lock"),
    ("scripts/chuk-release-keygen", "chuk-release-keygen"),
    ("scripts/chuk-release-keygen.lock", "chuk-release-keygen.lock"),
    ("scripts/chuk_release_lib.py", "chuk_release_lib.py"),
    ("scripts/host_release.py", "host_release.py"),
    ("agents/host/src/chuk_agents_host/updates/release.py", "release.py"),
)
EXECUTABLES = {"chuk-release", "chuk-release-keygen"}
SUMS = "SHA256SUMS"
OPT_ROOT = Path.home() / ".local" / "opt" / "chuk-release"
BIN_DIR = Path.home() / ".local" / "bin"
RECORD = Path.home() / ".local" / "share" / "chuk-release" / "signed.json"
KEYS_PY = "agents/host/src/chuk_agents_host/updates/keys.py"

#: Changes since the last signed release that get a loud flag.
SENSITIVE = (
    re.compile(r"^agents/host/src/chuk_agents_host/updates/"),
    re.compile(r"(^|/)uv\.lock$"),
    re.compile(r"(^|/)pyproject\.toml$"),
    re.compile(r"^agents/host/build-requirements\.(txt|in)$"),
    re.compile(r"^scripts/install\.sh$"),
    re.compile(r"^scripts/agents-bootstrap\.sh$"),
    re.compile(r"^scripts/(host_release\.py|chuk-release.*|chuk_release_lib\.py)$"),
    re.compile(r"^\.github/workflows/host-release\.yml$"),
)


class Refused(Exception):
    """The tool stops; the message says why."""


# -- where it runs ------------------------------------------------------------


def tracked_by_git(path: Path) -> bool:
    proc = subprocess.run(
        ["git", "-C", str(path.parent), "ls-files", "--error-unmatch", path.name],
        capture_output=True,
    )
    return proc.returncode == 0


def is_installed_copy(here: Path, opt_root: Path = OPT_ROOT) -> bool:
    """True only for ``<opt_root>/<id>/`` with its sums file, untracked by any
    git (a home directory may itself be a git repo)."""
    here = here.resolve()
    return (
        here.parent == opt_root.resolve()
        and (here / SUMS).is_file()
        and not tracked_by_git(here / "chuk_release_lib.py")
    )


def file_sums(directory: Path) -> dict[str, str]:
    return {
        name: hashlib.sha256((directory / name).read_bytes()).hexdigest()
        for _src, name in SIGNER_FILES
    }


def verify_install(directory: Path) -> None:
    """The installed copy checks its own files against the sums written at
    install time. Not a defence against an attacker on the PC; it catches an
    edit by mistake and a half-copied install."""
    try:
        recorded = json.loads((directory / SUMS).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        raise Refused(f"{directory} has no {SUMS}: install the signer again") from None
    if recorded != file_sums(directory):
        raise Refused(f"the installed signer in {directory} was changed after install")


def installed_dir(opt_root: Path = OPT_ROOT) -> Path | None:
    cur = opt_root / "current"
    return cur.resolve() if cur.is_symlink() else None


def diff_text(old_dir: Path | None, repo: Path) -> str:
    out: list[str] = []
    for src, name in SIGNER_FILES:
        new = (repo / src).read_text(encoding="utf-8").splitlines(keepends=True)
        old = (
            (old_dir / name).read_text(encoding="utf-8").splitlines(keepends=True)
            if old_dir is not None and (old_dir / name).is_file()
            else []
        )
        out.extend(difflib.unified_diff(old, new, f"installed/{name}", f"repo/{src}"))
    return "".join(out)


def install_from(repo: Path, opt_root: Path = OPT_ROOT, bin_dir: Path = BIN_DIR) -> Path:
    """Copy the signer out of ``repo`` into ``opt_root/<id>`` and point
    ``current`` and the two commands at it. The caller showed the diff and
    got a typed "yes" first."""
    for src, _name in SIGNER_FILES:
        if not (repo / src).is_file():
            raise Refused(f"{repo} has no {src}")
    digest = hashlib.sha256()
    for src, _name in SIGNER_FILES:
        digest.update((repo / src).read_bytes())
    target = opt_root / digest.hexdigest()[:16]
    tmp = opt_root / f".{target.name}.tmp"
    shutil.rmtree(tmp, ignore_errors=True)
    tmp.mkdir(parents=True, mode=0o700)
    for src, name in SIGNER_FILES:
        shutil.copyfile(repo / src, tmp / name)
        os.chmod(tmp / name, 0o500 if name in EXECUTABLES else 0o400)
    sums = tmp / SUMS
    sums.write_text(json.dumps(file_sums(tmp), indent=2, sort_keys=True), encoding="utf-8")
    os.chmod(sums, 0o400)
    if target.exists():
        shutil.rmtree(target)
    os.rename(tmp, target)
    link = opt_root / ".current.tmp"
    if link.is_symlink():
        link.unlink()
    os.symlink(target.name, link)
    os.replace(link, opt_root / "current")
    bin_dir.mkdir(parents=True, exist_ok=True)
    for name in EXECUTABLES:
        # A wrapper, not a link: uv finds <script>.lock next to the real path.
        cmd = bin_dir / name
        if cmd.is_symlink() or cmd.exists():
            cmd.unlink()
        real = opt_root / "current" / name
        cmd.write_text(f'#!/bin/sh\nexec "{real}" "$@"\n', encoding="utf-8")
        os.chmod(cmd, 0o755)
    return target


# -- what was signed before ----------------------------------------------------


@dataclass
class SignedRecord:
    """Every release this PC signed: the local truth, not GitHub's."""

    path: Path = RECORD
    entries: list[dict] = field(default_factory=list)

    @classmethod
    def load(cls, path: Path = RECORD) -> "SignedRecord":
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except FileNotFoundError:
            data = []
        except ValueError:
            raise Refused(f"{path} is not readable JSON; fix it by hand") from None
        return cls(path, data if isinstance(data, list) else [])

    def last(self) -> dict | None:
        def key(e: dict) -> tuple[int, ...]:
            return tuple(int(p) for p in e["version"].split("."))

        return max(self.entries, key=key) if self.entries else None

    def add(self, version: str, tag: str, sha: str, keys: list[list[str]]) -> None:
        self.entries.append(
            {"version": version, "tag": tag, "sha": sha, "keys": keys, "at": int(time.time())}
        )
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.entries, indent=2), encoding="utf-8")
        os.replace(tmp, self.path)


# -- the review before the passphrase -------------------------------------------


def git(repo: Path, *args: str) -> str:
    proc = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True)
    if proc.returncode != 0:
        raise Refused(f"git {' '.join(args[:2])} failed: {proc.stderr.strip()[-200:]}")
    return proc.stdout


def pinned_keys_at(repo: Path, sha: str) -> list[list[str]]:
    text = git(repo, "show", f"{sha}:{KEYS_PY}")
    return [list(p) for p in re.findall(r'\(\s*"(owner|backup)",\s*"([^"]+)"\s*\)', text)]


@dataclass
class Review:
    keys: list[list[str]]
    last: dict | None
    log: str = ""
    flagged: list[str] = field(default_factory=list)
    key_change: bool = False
    warnings: list[str] = field(default_factory=list)


def review(repo: Path, sha: str, version: str, record: SignedRecord, *, rotate: bool, first: bool) -> Review:
    """Everything that must hold before the key is touched. Raises Refused."""
    keys = pinned_keys_at(repo, sha)
    if len(keys) != 2:
        raise Refused(f"{KEYS_PY} at {sha[:12]} does not pin exactly two keys")
    last = record.last()
    r = Review(keys=keys, last=last)
    if last is None:
        if not first:
            raise Refused(
                "no release was signed on this PC yet. For the very first one, "
                "check keys.py by hand and run again with --first"
            )
        r.warnings.append("FIRST RELEASE: keys.py at this commit becomes the trusted baseline")
        return r
    want = tuple(int(p) for p in version.split("."))
    have = tuple(int(p) for p in last["version"].split("."))
    if want <= have:
        raise Refused(f"{version} is not newer than the last signed {last['version']}")
    proc = subprocess.run(
        ["git", "-C", str(repo), "merge-base", "--is-ancestor", last["sha"], sha], capture_output=True
    )
    if proc.returncode != 0:
        raise Refused(
            f"{sha[:12]} does not descend from the last signed release "
            f"{last['tag']} ({last['sha'][:12]}): history was rewritten or this is another branch"
        )
    if keys != last["keys"]:
        r.key_change = True
        if not rotate:
            raise Refused(
                "keys.py changed since the last signed release "
                f"{last['tag']}:\n  before {last['keys']}\n  now    {keys}\n"
                "Refused. Only for a planned key rotation: run again with --rotate."
            )
        r.warnings.append(
            "KEY ROTATION: this release changes the pinned keys. Every host will trust the "
            f"new set after it.\n  before {last['keys']}\n  now    {keys}"
        )
    r.log = git(repo, "log", "--stat", "--format=%h %an %cI%n    %s", f"{last['sha']}..{sha}")
    changed = git(repo, "diff", "--name-only", f"{last['sha']}..{sha}").split()
    r.flagged = [p for p in changed if any(rx.search(p) for rx in SENSITIVE)]
    return r


def check_key_file(path: Path) -> None:
    st = path.stat()
    if st.st_mode & 0o077:
        raise Refused(f"{path} is readable by others (mode {oct(st.st_mode & 0o777)}); chmod 600 it")
    if st.st_uid != os.getuid():
        raise Refused(f"{path} belongs to another user")
