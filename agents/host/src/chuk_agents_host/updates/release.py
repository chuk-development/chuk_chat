"""The host release format (CHAT-263, docs/agents/HOST_UPDATES.md).

A release is three GitHub Release assets under the tag ``host-v<version>``:

- ``chuk-agents-host-<version>.tar.gz`` — the source of ``agents/``,
  ``scripts/`` and ``tools/agents-extension-mcp`` at one commit. Built
  deterministically (sorted, mtime 0, owner 0, modes 644/755), so the owner
  can rebuild the tree hash from his own checkout. Python dependencies are
  pinned by hash in the ``uv.lock`` files inside it.
- ``manifest.json`` — version, git sha, sha256 + size + tree hash of the
  tarball, minimum app version, capabilities. Written by CI, unsigned.
- ``manifest.json.sig`` — the Ed25519 signature over
  ``SIGNING_CONTEXT + manifest bytes``. Made only on the owner's PC.

A host trusts a release only after :func:`verify_release`: the signature
verifies against a pinned key (checked before the manifest is even parsed),
the version is strictly higher than the running one, and the tarball's
sha256 and size match. Then :func:`safe_extract` checks every member.

Standard library plus ``cryptography`` (only for the signature). The owner's
scripts load this file by path, so it must not import the host package.
"""

from __future__ import annotations

import base64
import gzip
import hashlib
import io
import json
import os
import re
import tarfile
from dataclasses import dataclass
from pathlib import Path, PurePosixPath
from typing import BinaryIO, Iterable, Sequence

SCHEMA = 1
PRODUCT = "chuk-agents-host"
TAG_PREFIX = "host-v"
MANIFEST_NAME = "manifest.json"
SIGNATURE_NAME = "manifest.json.sig"
#: Domain separation: the key signs host release manifests and nothing else.
SIGNING_CONTEXT = b"chuk-agents-host-release/v1\n"
#: The parts of the repository a release holds (same list as
#: scripts/agents-bootstrap.sh ``SOURCE_PATHS``).
SOURCE_PATHS = ("agents", "scripts", "tools/agents-extension-mcp")

MAX_MANIFEST_BYTES = 64 * 1024
MAX_SIGNATURE_BYTES = 4 * 1024
MAX_TARBALL_BYTES = 256 * 1024 * 1024
MAX_MEMBERS = 20_000

_HEX40 = re.compile(r"\A[0-9a-f]{40}\Z")
_HEX64 = re.compile(r"\A[0-9a-f]{64}\Z")
_VERSION = re.compile(r"\A(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})\Z")
_CAPABILITY = re.compile(r"\A[a-z0-9_.-]{1,64}\Z")


class ReleaseError(Exception):
    """A release that must not be installed. The message is safe to log."""


class SignatureError(ReleaseError):
    """No pinned key made this signature."""


class DowngradeError(ReleaseError):
    """The release is not newer than the running host."""


class HashMismatchError(ReleaseError):
    """A file is not the one the signed manifest names."""


# -- versions ---------------------------------------------------------------


@dataclass(frozen=True, order=True)
class Version:
    """``MAJOR.MINOR.PATCH``, plain integers, nothing else."""

    major: int
    minor: int
    patch: int

    @classmethod
    def parse(cls, text: object) -> "Version":
        if not isinstance(text, str):
            raise ReleaseError("version must be a string")
        m = _VERSION.match(text)
        if not m:
            raise ReleaseError(f"bad version {text[:40]!r}")
        return cls(int(m.group(1)), int(m.group(2)), int(m.group(3)))

    def __str__(self) -> str:
        return f"{self.major}.{self.minor}.{self.patch}"


#: The version of a host that is not a signed release (a source install by
#: the bootstrap, or a fleet_patch ref). Every release is newer.
UNRELEASED = Version(0, 0, 0)


def tag_for(version: Version) -> str:
    return f"{TAG_PREFIX}{version}"


def tarball_name(version: Version) -> str:
    return f"{PRODUCT}-{version}.tar.gz"


# -- manifest ---------------------------------------------------------------


@dataclass(frozen=True)
class Manifest:
    version: Version
    tag: str
    git_sha: str
    created_at: str
    min_app_version: str
    capabilities: tuple[str, ...]
    tarball: str
    tarball_sha256: str
    tarball_size: int
    tree_sha256: str
    raw: bytes

    def summary(self) -> dict:
        return {
            "version": str(self.version),
            "git_sha": self.git_sha,
            "min_app_version": self.min_app_version,
        }


def build_manifest(
    *,
    version: Version,
    git_sha: str,
    created_at: str,
    min_app_version: str,
    capabilities: Iterable[str],
    tarball_sha256: str,
    tarball_size: int,
    tree_sha256: str,
) -> bytes:
    """The manifest bytes CI publishes. Sorted keys, so two builds of one
    commit give the same bytes."""
    doc = {
        "schema": SCHEMA,
        "product": PRODUCT,
        "version": str(version),
        "tag": tag_for(version),
        "git_sha": git_sha,
        "created_at": created_at,
        "min_app_version": min_app_version,
        "capabilities": sorted(set(capabilities)),
        "files": [
            {
                "name": tarball_name(version),
                "sha256": tarball_sha256,
                "size": tarball_size,
                "tree_sha256": tree_sha256,
            }
        ],
    }
    raw = (json.dumps(doc, indent=2, sort_keys=True) + "\n").encode("utf-8")
    parse_manifest(raw)  # never publish what a host would refuse
    return raw


def parse_manifest(raw: bytes) -> Manifest:
    """Strict: every field present and well formed. Call it only on bytes
    whose signature already verified (or in tools that build them)."""
    if not isinstance(raw, (bytes, bytearray)) or len(raw) > MAX_MANIFEST_BYTES:
        raise ReleaseError("manifest missing or too large")
    try:
        doc = json.loads(bytes(raw).decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise ReleaseError(f"manifest is not JSON: {type(exc).__name__}") from None
    if not isinstance(doc, dict):
        raise ReleaseError("manifest is not an object")
    if doc.get("schema") != SCHEMA:
        raise ReleaseError("unknown manifest schema")
    if doc.get("product") != PRODUCT:
        raise ReleaseError("manifest is not for the Agents host")
    version = Version.parse(doc.get("version"))
    tag = doc.get("tag")
    if tag != tag_for(version):
        raise ReleaseError("manifest tag does not match its version")
    git_sha = doc.get("git_sha")
    if not isinstance(git_sha, str) or not _HEX40.match(git_sha):
        raise ReleaseError("manifest git_sha is not a full commit id")
    created_at = doc.get("created_at")
    if not isinstance(created_at, str) or len(created_at) > 40:
        raise ReleaseError("manifest created_at is bad")
    min_app = doc.get("min_app_version")
    if not isinstance(min_app, str) or not re.match(r"\A[0-9]+(\.[0-9]+){0,3}\Z", min_app):
        raise ReleaseError("manifest min_app_version is bad")
    caps = doc.get("capabilities")
    if not isinstance(caps, list) or not all(
        isinstance(c, str) and _CAPABILITY.match(c) for c in caps
    ):
        raise ReleaseError("manifest capabilities are bad")
    files = doc.get("files")
    if not isinstance(files, list) or len(files) != 1 or not isinstance(files[0], dict):
        raise ReleaseError("manifest must name exactly one file")
    entry = files[0]
    if entry.get("name") != tarball_name(version):
        raise ReleaseError("manifest file name does not match its version")
    sha = entry.get("sha256")
    tree = entry.get("tree_sha256")
    size = entry.get("size")
    if not isinstance(sha, str) or not _HEX64.match(sha):
        raise ReleaseError("manifest sha256 is bad")
    if not isinstance(tree, str) or not _HEX64.match(tree):
        raise ReleaseError("manifest tree_sha256 is bad")
    if not isinstance(size, int) or isinstance(size, bool) or not 0 < size <= MAX_TARBALL_BYTES:
        raise ReleaseError("manifest size is bad")
    return Manifest(
        version=version,
        tag=tag,
        git_sha=git_sha,
        created_at=created_at,
        min_app_version=min_app,
        capabilities=tuple(caps),
        tarball=entry["name"],
        tarball_sha256=sha,
        tarball_size=size,
        tree_sha256=tree,
        raw=bytes(raw),
    )


# -- signature ----------------------------------------------------------------


def signing_message(manifest_raw: bytes) -> bytes:
    return SIGNING_CONTEXT + bytes(manifest_raw)


def key_id(public_key: bytes) -> str:
    """A short public name of a key (first 16 hex of its sha256)."""
    return hashlib.sha256(public_key).hexdigest()[:16]


def encode_signature(signature: bytes, public_key: bytes) -> bytes:
    if len(signature) != 64 or len(public_key) != 32:
        raise ReleaseError("an Ed25519 signature is 64 bytes, a key 32")
    doc = {
        "alg": "ed25519",
        "key_id": key_id(public_key),
        "sig": base64.b64encode(signature).decode("ascii"),
    }
    return (json.dumps(doc, sort_keys=True) + "\n").encode("ascii")


def decode_signature(raw: bytes) -> bytes:
    if not isinstance(raw, (bytes, bytearray)) or len(raw) > MAX_SIGNATURE_BYTES:
        raise SignatureError("signature missing or too large")
    try:
        doc = json.loads(bytes(raw).decode("ascii"))
        if not isinstance(doc, dict) or doc.get("alg") != "ed25519":
            raise ValueError("alg")
        sig = base64.b64decode(doc["sig"], validate=True)
    except Exception:  # noqa: BLE001 - every malformed signature is one error
        raise SignatureError("signature file is malformed") from None
    if len(sig) != 64:
        raise SignatureError("signature has the wrong length")
    return sig


def verify_signature(manifest_raw: bytes, signature_raw: bytes, keys: Sequence[bytes]) -> str:
    """The key id of the pinned key that made the signature. Raises
    :class:`SignatureError` when none did."""
    from cryptography.exceptions import InvalidSignature
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

    if not keys:
        raise SignatureError("no pinned key: every update is refused")
    sig = decode_signature(signature_raw)
    message = signing_message(manifest_raw)
    for raw_key in keys:
        try:
            Ed25519PublicKey.from_public_bytes(raw_key).verify(sig, message)
        except (InvalidSignature, ValueError):
            continue
        return key_id(raw_key)
    raise SignatureError("the signature was not made by a pinned key")


def sign_manifest(manifest_raw: bytes, private_key) -> bytes:
    """Sign with an ``Ed25519PrivateKey`` (owner tooling and tests only)."""
    from cryptography.hazmat.primitives import serialization

    sig = private_key.sign(signing_message(manifest_raw))
    pub = private_key.public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw
    )
    return encode_signature(sig, pub)


# -- files ----------------------------------------------------------------------


def sha256_file(path: Path) -> tuple[str, int]:
    h = hashlib.sha256()
    size = 0
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
            size += len(chunk)
    return h.hexdigest(), size


def verify_release(
    manifest_raw: bytes,
    signature_raw: bytes,
    tarball: Path | None,
    *,
    keys: Sequence[bytes],
    running: Version,
) -> Manifest:
    """Everything a host checks before it unpacks a release. Order matters:
    the signature first, so no unsigned byte is ever parsed as a manifest."""
    verify_signature(manifest_raw, signature_raw, keys)
    manifest = parse_manifest(manifest_raw)
    if not manifest.version > running:
        raise DowngradeError(
            f"release {manifest.version} is not newer than the running {running}"
        )
    if tarball is not None:
        verify_tarball(manifest, tarball)
    return manifest


def verify_tarball(manifest: Manifest, tarball: Path) -> None:
    sha, size = sha256_file(tarball)
    if size != manifest.tarball_size or sha != manifest.tarball_sha256:
        raise HashMismatchError(f"{manifest.tarball} does not match the signed manifest")
    if tree_hash_of_tarball(tarball) != manifest.tree_sha256:
        raise HashMismatchError(f"{manifest.tarball} tree does not match the signed manifest")


# -- tree hash and the deterministic tarball -------------------------------------


def _member_ok(name: str) -> bool:
    p = PurePosixPath(name)
    if p.is_absolute() or not p.parts or any(part in ("", ".", "..") for part in p.parts):
        return False
    if "\\" in name or "\x00" in name:
        return False
    return any(name == s or name.startswith(s + "/") for s in SOURCE_PATHS)


def tree_digest(entries: Iterable[tuple[str, bool, str]]) -> str:
    """sha256 over ``"<644|755> <sha256> <path>\\n"`` per file, sorted by
    path. Independent of compression and archive order."""
    lines = sorted(
        f"{'755' if exe else '644'} {sha} {path}\n" for path, exe, sha in entries
    )
    return hashlib.sha256("".join(lines).encode("utf-8")).hexdigest()


def _iter_tar_files(tar: tarfile.TarFile):
    count = 0
    for member in tar:
        count += 1
        if count > MAX_MEMBERS:
            raise ReleaseError("release archive has too many members")
        if member.isdir():
            if not _member_ok(member.name.rstrip("/")):
                raise ReleaseError(f"release archive member outside the source: {member.name[:80]!r}")
            continue
        if not member.isfile():
            raise ReleaseError(f"release archive member is not a plain file: {member.name[:80]!r}")
        if not _member_ok(member.name):
            raise ReleaseError(f"release archive member outside the source: {member.name[:80]!r}")
        yield member


def tree_hash_of_tarball(path: Path) -> str:
    entries: list[tuple[str, bool, str]] = []
    seen: set[str] = set()
    with tarfile.open(path, "r:gz") as tar:
        for member in _iter_tar_files(tar):
            if member.name in seen:
                raise ReleaseError(f"release archive repeats {member.name[:80]!r}")
            seen.add(member.name)
            fh = tar.extractfile(member)
            assert fh is not None
            h = hashlib.sha256()
            for chunk in iter(lambda: fh.read(1 << 20), b""):
                h.update(chunk)
            entries.append((member.name, bool(member.mode & 0o111), h.hexdigest()))
    if not entries:
        raise ReleaseError("release archive is empty")
    return tree_digest(entries)


def tree_hash_of_files(files: Iterable[tuple[str, bool, bytes]]) -> str:
    return tree_digest((p, exe, hashlib.sha256(data).hexdigest()) for p, exe, data in files)


def write_deterministic_tarball(files: Iterable[tuple[str, bool, bytes]], out: BinaryIO) -> None:
    """``files``: ``(path, executable, content)``. Same input, same bytes:
    sorted, no directories, mtime 0, uid/gid 0, no user names, gzip mtime 0."""
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.PAX_FORMAT) as tar:
        for path, exe, data in sorted(files, key=lambda f: f[0]):
            if not _member_ok(path):
                raise ReleaseError(f"refusing to pack {path!r}")
            info = tarfile.TarInfo(path)
            info.size = len(data)
            info.mtime = 0
            info.mode = 0o755 if exe else 0o644
            info.uid = info.gid = 0
            info.uname = info.gname = ""
            tar.addfile(info, io.BytesIO(data))
    with gzip.GzipFile(fileobj=out, mode="wb", compresslevel=9, mtime=0, filename="") as gz:
        gz.write(buf.getvalue())


def safe_extract(tarball: Path, dest: Path) -> None:
    """Unpack a verified release into an empty ``dest``. Plain files and
    directories under the source paths only; no links, no devices, no path
    that leaves ``dest``. Modes become 644/755."""
    dest.mkdir(parents=True, exist_ok=True)
    root = dest.resolve()
    with tarfile.open(tarball, "r:gz") as tar:
        for member in _iter_tar_files(tar):
            target = (root / member.name).resolve()
            if root not in target.parents:
                raise ReleaseError(f"release archive member escapes: {member.name[:80]!r}")
            target.parent.mkdir(parents=True, exist_ok=True)
            fh = tar.extractfile(member)
            assert fh is not None
            mode = 0o755 if member.mode & 0o111 else 0o644
            fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode)
            with os.fdopen(fd, "wb") as out:
                for chunk in iter(lambda: fh.read(1 << 20), b""):
                    out.write(chunk)
            os.chmod(target, mode)
