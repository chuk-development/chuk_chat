#!/usr/bin/env python3
"""Build the UNSIGNED Agents host release (CHAT-263, docs/agents/HOST_UPDATES.md).

    python3 scripts/host_release.py build --version 1.2.0 --out dist/host [--ref HEAD]
    python3 scripts/host_release.py tree --ref host-v1.2.0     # tree hash of a commit
    python3 scripts/host_release.py tree --tarball file.tar.gz # tree hash of an archive

CI runs ``build`` on a ``host-v*`` tag and publishes the tarball and
manifest.json as a prerelease. The owner's ``scripts/chuk-release`` uses the
same functions to rebuild the tree hash from his own checkout. The tarball
is deterministic: the same commit gives the same bytes.

Standard library only. The release format lives in
agents/host/src/chuk_agents_host/updates/release.py, loaded by path here.
"""

from __future__ import annotations

import argparse
import importlib.util
import io
import re
import subprocess
import sys
import tarfile
from datetime import datetime, timezone
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
RELEASE_PY = REPO / "agents/host/src/chuk_agents_host/updates/release.py"
CAPABILITY_RE = re.compile(r'^[A-Z][A-Z0-9_]*CAPABILITY\s*=\s*"([a-z0-9_.-]{1,64})"', re.M)
DEFAULT_MIN_APP_VERSION = "1.0.0"


def load_release(path: Path = RELEASE_PY):
    spec = importlib.util.spec_from_file_location("chuk_host_release_format", path)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = mod
    spec.loader.exec_module(mod)
    return mod


def git(*args: str, repo: Path = REPO) -> bytes:
    return subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True).stdout


def commit_of(ref: str, repo: Path = REPO) -> str:
    return git("rev-parse", "--verify", f"{ref}^{{commit}}", repo=repo).decode().strip()


def files_at(sha: str, rel, repo: Path = REPO) -> list[tuple[str, bool, bytes]]:
    """``(path, executable, content)`` of the release paths at a commit."""
    present = [p for p in rel.SOURCE_PATHS if git("ls-tree", "--name-only", sha, "--", p, repo=repo).strip()]
    raw = git("archive", "--format=tar", sha, "--", *present, repo=repo)
    out = []
    with tarfile.open(fileobj=io.BytesIO(raw), mode="r:") as tar:
        for m in tar:
            if m.isdir() or m.type == tarfile.XGLTYPE or m.name == "pax_global_header":
                continue
            if not m.isfile():
                raise SystemExit(f"refusing a non-file in the release tree: {m.name}")
            fh = tar.extractfile(m)
            assert fh is not None
            out.append((m.name, bool(m.mode & 0o111), fh.read()))
    return out


def capabilities_of(files: list[tuple[str, bool, bytes]]) -> list[str]:
    caps: set[str] = set()
    for path, _exe, data in files:
        if path.startswith("agents/") and path.endswith(".py") and "/tests/" not in path:
            caps.update(CAPABILITY_RE.findall(data.decode("utf-8", "replace")))
    return sorted(caps)


def commit_time(sha: str, repo: Path = REPO) -> str:
    stamp = int(git("show", "-s", "--format=%ct", sha, repo=repo).decode().strip())
    return datetime.fromtimestamp(stamp, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def build(version: str, out: Path, ref: str = "HEAD", min_app: str = DEFAULT_MIN_APP_VERSION, repo: Path = REPO) -> tuple[Path, Path]:
    rel = load_release()
    v = rel.Version.parse(version)
    sha = commit_of(ref, repo)
    files = files_at(sha, rel, repo)
    out.mkdir(parents=True, exist_ok=True)
    tarball = out / rel.tarball_name(v)
    with open(tarball, "wb") as fh:
        rel.write_deterministic_tarball(files, fh)
    digest, size = rel.sha256_file(tarball)
    tree = rel.tree_hash_of_files(files)
    assert rel.tree_hash_of_tarball(tarball) == tree
    manifest = rel.build_manifest(
        version=v,
        git_sha=sha,
        created_at=commit_time(sha, repo),
        min_app_version=min_app,
        capabilities=capabilities_of(files),
        tarball_sha256=digest,
        tarball_size=size,
        tree_sha256=tree,
    )
    path = out / rel.MANIFEST_NAME
    path.write_bytes(manifest)
    return tarball, path


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="host_release.py")
    sub = ap.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build")
    b.add_argument("--version", required=True)
    b.add_argument("--out", required=True, type=Path)
    b.add_argument("--ref", default="HEAD")
    b.add_argument("--min-app-version", default=DEFAULT_MIN_APP_VERSION)
    t = sub.add_parser("tree")
    g = t.add_mutually_exclusive_group(required=True)
    g.add_argument("--ref")
    g.add_argument("--tarball", type=Path)
    args = ap.parse_args(argv)
    rel = load_release()
    if args.cmd == "build":
        tarball, manifest = build(args.version, args.out, args.ref, args.min_app_version)
        print(f"tarball:  {tarball}")
        print(f"manifest: {manifest}")
        return 0
    if args.tarball:
        print(rel.tree_hash_of_tarball(args.tarball))
    else:
        print(rel.tree_hash_of_files(files_at(commit_of(args.ref), rel)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
