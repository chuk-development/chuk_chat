"""Signed automatic host updates (CHAT-263, docs/agents/HOST_UPDATES.md).

Test keys only, made fresh per test run. No network: the release shelf is a
fake, and the environment build (uv sync) is a recording fake runner.
"""

from __future__ import annotations

import io
import json
import os
import subprocess
import tarfile
from pathlib import Path

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from chuk_agents_host.updates import keys as keys_mod
from chuk_agents_host.updates.installer import (
    GUARD_MARKER,
    Installer,
    Layout,
    Running,
    detect_running,
    ensure_launcher_guard,
    render_launcher,
)
from chuk_agents_host.updates.release import (
    DowngradeError,
    HashMismatchError,
    ReleaseError,
    SignatureError,
    UNRELEASED,
    Version,
    build_manifest,
    safe_extract,
    sha256_file,
    sign_manifest,
    tarball_name,
    tree_hash_of_files,
    tree_hash_of_tarball,
    verify_release,
    write_deterministic_tarball,
)
from chuk_agents_host.updates.service import (
    RESTART_EXIT_CODE,
    STATUS_FRAME,
    UPDATE_CAPABILITY,
    HostUpdateService,
    build_update_service,
)
from chuk_agents_host.updates.source import (
    DOWNLOAD_PREFIX,
    Candidate,
    candidates_from_listing,
)

REPO_ROOT = Path(__file__).resolve().parents[3]
SHA = "a" * 40


def _raw_pub(key: Ed25519PrivateKey) -> bytes:
    return key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)


def _files(marker: str = "v") -> list[tuple[str, bool, bytes]]:
    return [
        ("agents/host/pyproject.toml", False, b"[project]\nname='x'\n"),
        ("agents/host/src/chuk_agents_host/__init__.py", False, marker.encode()),
        ("scripts/install.sh", True, b"#!/bin/sh\n"),
        ("agents/host/build-requirements.txt", False, b"hatchling==1.27.0 --hash=sha256:00\n"),
    ]


class Release:
    """One signed test release in a directory."""

    def __init__(self, tmp: Path, version: str, key: Ed25519PrivateKey, *, marker: str = "") -> None:
        self.version = Version.parse(version)
        tmp.mkdir(parents=True, exist_ok=True)
        files = _files(marker or version)
        self.tarball = tmp / tarball_name(self.version)
        with open(self.tarball, "wb") as fh:
            write_deterministic_tarball(files, fh)
        sha, size = sha256_file(self.tarball)
        self.manifest = build_manifest(
            version=self.version,
            git_sha=SHA,
            created_at="2026-12-11T00:00:00Z",
            min_app_version="1.0.120",
            capabilities=["host_update", "thread_reads"],
            tarball_sha256=sha,
            tarball_size=size,
            tree_sha256=tree_hash_of_files(files),
        )
        self.signature = sign_manifest(self.manifest, key)
        tag = f"host-v{version}"
        self.candidate = Candidate(
            self.version,
            tag,
            f"{DOWNLOAD_PREFIX}{tag}/manifest.json",
            f"{DOWNLOAD_PREFIX}{tag}/manifest.json.sig",
            f"{DOWNLOAD_PREFIX}{tag}/{tarball_name(self.version)}",
        )


class FakeSource:
    def __init__(self, releases: list[Release]) -> None:
        self.releases = releases
        self.fetched: list[str] = []

    def _find(self, url: str) -> tuple[Release, str]:
        for r in self.releases:
            for kind, u in (
                ("manifest", r.candidate.manifest_url),
                ("sig", r.candidate.signature_url),
                ("tar", r.candidate.tarball_url),
            ):
                if u == url:
                    return r, kind
        raise AssertionError(url)

    def candidates(self) -> list[Candidate]:
        return sorted((r.candidate for r in self.releases), key=lambda c: c.version, reverse=True)

    def fetch_small(self, url: str, limit: int) -> bytes:
        self.fetched.append(url)
        r, kind = self._find(url)
        return r.manifest if kind == "manifest" else r.signature

    def fetch_file(self, url: str, dest: Path, limit: int) -> None:
        self.fetched.append(url)
        r, _ = self._find(url)
        dest.write_bytes(r.tarball.read_bytes())


class FakeRunner:
    def __init__(self) -> None:
        self.calls: list[list[str]] = []

    def __call__(self, argv, env) -> None:
        self.calls.append(list(argv))


@pytest.fixture()
def key() -> Ed25519PrivateKey:
    return Ed25519PrivateKey.generate()


@pytest.fixture()
def backup() -> Ed25519PrivateKey:
    return Ed25519PrivateKey.generate()


# -- manifest verification ---------------------------------------------------


def test_a_signed_newer_release_verifies(tmp_path, key, backup):
    rel = Release(tmp_path, "1.2.0", key)
    m = verify_release(rel.manifest, rel.signature, rel.tarball, keys=[_raw_pub(key), _raw_pub(backup)], running=Version(1, 1, 9))
    assert m.version == Version(1, 2, 0) and m.git_sha == SHA


def test_the_backup_key_alone_is_enough(tmp_path, key, backup):
    rel = Release(tmp_path, "1.0.0", backup)
    verify_release(rel.manifest, rel.signature, rel.tarball, keys=[_raw_pub(key), _raw_pub(backup)], running=UNRELEASED)


def test_a_changed_manifest_byte_breaks_the_signature(tmp_path, key):
    rel = Release(tmp_path, "1.0.0", key)
    forged = rel.manifest.replace(b'"min_app_version": "1.0.120"', b'"min_app_version": "1.0.121"')
    assert forged != rel.manifest
    with pytest.raises(SignatureError):
        verify_release(forged, rel.signature, rel.tarball, keys=[_raw_pub(key)], running=UNRELEASED)


def test_a_signature_by_an_unpinned_key_is_refused(tmp_path, key, backup):
    rel = Release(tmp_path, "1.0.0", Ed25519PrivateKey.generate())
    with pytest.raises(SignatureError):
        verify_release(rel.manifest, rel.signature, rel.tarball, keys=[_raw_pub(key), _raw_pub(backup)], running=UNRELEASED)


def test_garbage_signature_files_are_refused(tmp_path, key):
    rel = Release(tmp_path, "1.0.0", key)
    for bad in (b"", b"{}", b"not json", json.dumps({"alg": "rsa", "sig": "AA=="}).encode()):
        with pytest.raises(SignatureError):
            verify_release(rel.manifest, bad, None, keys=[_raw_pub(key)], running=UNRELEASED)


def test_no_keys_means_no_update(tmp_path, key):
    rel = Release(tmp_path, "1.0.0", key)
    with pytest.raises(SignatureError):
        verify_release(rel.manifest, rel.signature, None, keys=[], running=UNRELEASED)


def test_a_tarball_that_differs_from_the_manifest_is_refused(tmp_path, key):
    rel = Release(tmp_path, "1.0.0", key)
    data = bytearray(rel.tarball.read_bytes())
    data[-5] ^= 0xFF
    rel.tarball.write_bytes(bytes(data))
    with pytest.raises(HashMismatchError):
        verify_release(rel.manifest, rel.signature, rel.tarball, keys=[_raw_pub(key)], running=UNRELEASED)


def test_a_wrong_tree_hash_is_refused_even_with_the_right_file_hash(tmp_path, key):
    rel = Release(tmp_path, "1.0.0", key)
    doc = json.loads(rel.manifest)
    doc["files"][0]["tree_sha256"] = "0" * 64
    raw = (json.dumps(doc, indent=2, sort_keys=True) + "\n").encode()
    with pytest.raises(HashMismatchError):
        verify_release(raw, sign_manifest(raw, key), rel.tarball, keys=[_raw_pub(key)], running=UNRELEASED)


@pytest.mark.parametrize("running", [Version(1, 0, 0), Version(1, 0, 1), Version(2, 0, 0)])
def test_no_downgrade_and_no_reinstall(tmp_path, key, running):
    rel = Release(tmp_path, "1.0.0", key)
    with pytest.raises(DowngradeError):
        verify_release(rel.manifest, rel.signature, rel.tarball, keys=[_raw_pub(key)], running=running)


def test_the_placeholder_keys_refuse_every_update():
    assert any(v.startswith("PLACEHOLDER") for _n, v in keys_mod.PINNED_PUBLIC_KEYS)
    with pytest.raises(keys_mod.PlaceholderKeysError):
        keys_mod.pinned_keys()
    with pytest.raises(keys_mod.PlaceholderKeysError):
        keys_mod.pinned_keys((("owner", "PLACEHOLDER-x"), ("backup", "AAAA")))


def test_two_distinct_real_keys_are_needed(key, backup):
    import base64

    a = base64.b64encode(_raw_pub(key)).decode()
    b = base64.b64encode(_raw_pub(backup)).decode()
    assert keys_mod.pinned_keys((("owner", a), ("backup", b))) == [_raw_pub(key), _raw_pub(backup)]
    with pytest.raises(ReleaseError):
        keys_mod.pinned_keys((("owner", a), ("backup", a)))


# -- tarball ---------------------------------------------------------------------


def test_the_tarball_is_deterministic(tmp_path):
    a, b = io.BytesIO(), io.BytesIO()
    write_deterministic_tarball(_files(), a)
    write_deterministic_tarball(list(reversed(_files())), b)
    assert a.getvalue() == b.getvalue()
    p = tmp_path / "x.tar.gz"
    p.write_bytes(a.getvalue())
    assert tree_hash_of_tarball(p) == tree_hash_of_files(_files())


def _evil_tar(path: Path, member: tarfile.TarInfo, data: bytes = b"x") -> None:
    with tarfile.open(path, "w:gz") as tar:
        member.size = len(data) if member.isfile() else 0
        tar.addfile(member, io.BytesIO(data) if member.isfile() else None)


@pytest.mark.parametrize(
    "name,kind",
    [
        ("../escape.py", tarfile.REGTYPE),
        ("/etc/passwd", tarfile.REGTYPE),
        ("agents/../../x", tarfile.REGTYPE),
        ("elsewhere/x.py", tarfile.REGTYPE),
        ("agents/link", tarfile.SYMTYPE),
        ("agents/hard", tarfile.LNKTYPE),
        ("agents/dev", tarfile.CHRTYPE),
    ],
)
def test_unsafe_archive_members_are_refused(tmp_path, name, kind):
    info = tarfile.TarInfo(name)
    info.type = kind
    if kind in (tarfile.SYMTYPE, tarfile.LNKTYPE):
        info.linkname = "/etc/passwd"
    tar = tmp_path / "evil.tar.gz"
    _evil_tar(tar, info)
    with pytest.raises(ReleaseError):
        safe_extract(tar, tmp_path / "out")
    with pytest.raises(ReleaseError):
        tree_hash_of_tarball(tar)
    assert not (tmp_path / "escape.py").exists()


def test_listing_takes_only_complete_host_releases():
    def rel(tag, names, draft=False, prefix=DOWNLOAD_PREFIX):
        return {
            "tag_name": tag,
            "draft": draft,
            "assets": [{"name": n, "browser_download_url": f"{prefix}{tag}/{n}"} for n in names],
        }

    full = ["manifest.json", "manifest.json.sig"]
    listing = [
        rel("v1.0.130", full + ["app.apk"]),
        rel("host-v1.2.0", full + ["chuk-agents-host-1.2.0.tar.gz"]),
        rel("host-v1.3.0", ["manifest.json", "chuk-agents-host-1.3.0.tar.gz"]),  # unsigned
        rel("host-v1.4.0", full + ["chuk-agents-host-1.4.0.tar.gz"], draft=True),
        rel("host-v1.5.0", full + ["chuk-agents-host-1.5.0.tar.gz"], prefix="https://evil.example/"),
        rel("host-v1.10.0", full + ["chuk-agents-host-1.10.0.tar.gz"]),
        rel("host-vX", full),
    ]
    got = candidates_from_listing(listing)
    assert [str(c.version) for c in got] == ["1.10.0", "1.2.0"]


# -- A/B installer ---------------------------------------------------------------


def _legacy_root(tmp_path: Path) -> Layout:
    root = tmp_path / "state"
    src = root / "src"
    (src / "agents" / "host").mkdir(parents=True)
    (src / "agents" / "host" / "pyproject.toml").write_text("x")
    (src / "scripts").mkdir()
    (src / "scripts" / "install.sh").write_text("x")
    (src / "agents" / "host" / "marker").write_text("legacy")
    return Layout(root)


def test_detect_running_tells_release_legacy_and_dev(tmp_path, key):
    layout = _legacy_root(tmp_path)
    mod = layout.src / "agents" / "host" / "src" / "chuk_agents_host" / "updates" / "x.py"
    r = detect_running(mod)
    assert (r.mode, r.layout, r.version) == ("legacy", layout, UNRELEASED)
    rel = Release(tmp_path / "rel", "1.4.2", key)
    inst = Installer(layout, run=FakeRunner(), uv="uv")
    m = verify_release(rel.manifest, rel.signature, rel.tarball, keys=[_raw_pub(key)], running=UNRELEASED)
    target = inst.install(m, rel.signature, rel.tarball)
    r = detect_running(target / "agents" / "host" / "src" / "chuk_agents_host" / "updates" / "x.py")
    assert (r.mode, r.version, r.git_sha) == ("release", Version(1, 4, 2), SHA)
    assert detect_running(REPO_ROOT / "agents" / "host" / "src" / "x.py").mode == "dev"


def test_install_switch_commit_and_rollback(tmp_path, key):
    layout = _legacy_root(tmp_path)
    runner = FakeRunner()
    inst = Installer(layout, run=runner, uv="/bin/uv")
    rel = Release(tmp_path / "rel", "1.0.0", key)
    m = verify_release(rel.manifest, rel.signature, rel.tarball, keys=[_raw_pub(key)], running=UNRELEASED)
    target = inst.install(m, rel.signature, rel.tarball)
    # Built in place: pinned build backends, the frozen lockfile with no
    # isolated (unpinned) build env, then a smoke test.
    host = target / "agents" / "host"
    assert runner.calls[0] == ["/bin/uv", "venv", "--quiet", str(host / ".venv")]
    assert runner.calls[1] == [
        "/bin/uv", "pip", "install", "--quiet", "--python", str(host / ".venv/bin/python"),
        "--require-hashes", "-r", str(target / "agents/host/build-requirements.txt"),
    ]
    assert runner.calls[2] == [
        "/bin/uv", "sync", "--quiet", "--frozen", "--inexact", "--no-build-isolation", "--project", str(host),
    ]
    assert runner.calls[-1] == [str(target / "agents/host/.venv/bin/agents-host"), "--help"]
    assert inst.is_complete("1.0.0")
    assert (target / "release.json").read_bytes() == rel.manifest
    # Nothing switched yet: the legacy tree still runs.
    assert not layout.src.is_symlink()

    inst.switch("1.0.0")
    assert layout.src.is_symlink() and os.readlink(layout.src) == "current"
    assert layout.current.resolve() == target.resolve()
    assert (layout.src / "agents" / "host" / "src" / "chuk_agents_host" / "__init__.py").read_text() == "1.0.0"
    assert inst.trial() == "1.0.0"
    previous = (layout.update_dir / "previous").read_text().strip()
    assert previous.startswith("releases/legacy-")

    assert inst.rollback()
    assert (layout.src / "agents" / "host" / "marker").read_text() == "legacy"
    assert inst.trial() is None

    inst.switch("1.0.0")
    inst.commit()
    assert inst.trial() is None
    # gc keeps current and previous.
    assert {p.name for p in layout.releases.iterdir()} == {"1.0.0", Path(previous).name}


def test_an_incomplete_release_is_never_switched_to(tmp_path, key):
    layout = _legacy_root(tmp_path)
    inst = Installer(layout, run=FakeRunner(), uv="uv")
    (layout.releases / "2.0.0").mkdir(parents=True)
    with pytest.raises(ReleaseError):
        inst.switch("2.0.0")
    assert not layout.current.exists()


def test_a_failed_build_leaves_no_complete_release(tmp_path, key):
    layout = _legacy_root(tmp_path)

    def broken(argv, env):
        raise ReleaseError("uv failed")

    inst = Installer(layout, run=broken, uv="uv")
    rel = Release(tmp_path / "rel", "1.0.0", key)
    m = verify_release(rel.manifest, rel.signature, rel.tarball, keys=[_raw_pub(key)], running=UNRELEASED)
    with pytest.raises(ReleaseError):
        inst.install(m, rel.signature, rel.tarball)
    assert not inst.is_complete("1.0.0")


# -- launcher guard ------------------------------------------------------------------


def _fake_release(root: Path, name: str) -> None:
    bin_dir = root / "releases" / name / "agents" / "host" / ".venv" / "bin"
    bin_dir.mkdir(parents=True)
    exe = bin_dir / "agents-host"
    exe.write_text(f"#!/bin/sh\necho {name}\n")
    exe.chmod(0o755)
    (root / "releases" / name / ".complete").write_text("x")


def test_the_launcher_guard_goes_back_after_three_failed_starts(tmp_path):
    root = tmp_path / "state"
    _fake_release(root, "1.0.0")
    _fake_release(root, "1.1.0")
    os.symlink("releases/1.1.0", root / "current")
    os.symlink("current", root / "src")
    upd = root / "update"
    upd.mkdir()
    (upd / "trial").write_text("1.1.0\n")
    (upd / "previous").write_text("releases/1.0.0\n")
    launcher = tmp_path / "agents-host"
    launcher.write_text(render_launcher(str(root), str(root / "src/agents/host/.venv/bin/agents-host")) + "\n")
    launcher.chmod(0o755)

    def start() -> str:
        return subprocess.run([str(launcher)], capture_output=True, text=True, timeout=30, check=True).stdout.strip()

    assert [start(), start(), start()] == ["1.1.0", "1.1.0", "1.1.0"]
    assert start() == "1.0.0"
    assert os.readlink(root / "current") == "releases/1.0.0"
    assert (upd / "guard_rolled_back").read_text().strip() == "1.1.0"
    assert not (upd / "trial").exists()
    assert start() == "1.0.0"


def test_without_a_trial_the_launcher_only_execs(tmp_path):
    root = tmp_path / "state"
    _fake_release(root, "1.0.0")
    os.symlink("releases/1.0.0", root / "current")
    os.symlink("current", root / "src")
    launcher = tmp_path / "agents-host"
    launcher.write_text(render_launcher(str(root), str(root / "src/agents/host/.venv/bin/agents-host")) + "\n")
    launcher.chmod(0o755)
    out = subprocess.run([str(launcher)], capture_output=True, text=True, timeout=30, check=True)
    assert out.stdout.strip() == "1.0.0"
    assert not (root / "update").exists()


def test_install_sh_writes_the_same_launcher(tmp_path):
    home = tmp_path / "home"
    (home / ".config").mkdir(parents=True)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("AGENTS_", "COWORK_", "XDG_DATA"))}
    env.update(HOME=str(home), XDG_CONFIG_HOME=str(home / ".config"))
    proc = subprocess.run(
        ["bash", str(REPO_ROOT / "scripts" / "install.sh"), "--no-runtime", "--no-env", "--no-service"],
        capture_output=True, text=True, timeout=180, env=env, cwd=str(home),
    )
    assert proc.returncode == 0, proc.stderr + proc.stdout
    body = (home / ".local" / "bin" / "agents-host").read_text(encoding="utf-8")
    venv_bin = REPO_ROOT / "agents" / "host" / ".venv" / "bin" / "agents-host"
    expected = render_launcher(str(home / ".local" / "share" / "chuk-agents"), str(venv_bin)) + "\n"
    assert body == expected


def test_an_old_launcher_gets_the_guard(tmp_path):
    launcher = tmp_path / "agents-host"
    launcher.write_text(
        "#!/usr/bin/env bash\n# Generated by agents install.sh — edit the checkout, not this file.\n"
        'set -euo pipefail\nexec "/s/src/agents/host/.venv/bin/agents-host" "$@"\n'
    )
    assert ensure_launcher_guard(launcher, tmp_path / "state", lambda _m: None)
    body = launcher.read_text()
    assert GUARD_MARKER in body and 'exec /s/src/agents/host/.venv/bin/agents-host "$@"' in body
    assert not ensure_launcher_guard(launcher, tmp_path / "state", lambda _m: None)
    other = tmp_path / "mine"
    other.write_text("#!/bin/sh\nexec something\n")
    assert not ensure_launcher_guard(other, tmp_path / "state", lambda _m: None)


# -- the service ---------------------------------------------------------------------


class Box:
    """A host in a legacy layout with a fake shelf, clock and restart."""

    def __init__(self, tmp_path: Path, releases: list[Release], *, keys, running=None, cloud=False):
        self.layout = _legacy_root(tmp_path)
        self.runner = FakeRunner()
        self.installer = Installer(self.layout, run=self.runner, uv="uv")
        self.source = FakeSource(releases)
        self.idle = True
        self.restarts: list = []
        self.now = 1000.0
        self.health = (True, "ok")
        self.relay: bool | None = None
        self.sent: list[dict] = []
        self.svc = HostUpdateService(
            running=running or Running("legacy", self.layout, UNRELEASED, ""),
            installer=self.installer,
            source=self.source,
            is_idle=lambda: self.idle,
            relay_state=lambda: self.relay,
            health_probe=lambda: self.health,
            request_restart=self.restarts.append,
            can_restart=True,
            cloud=cloud,
            notify=self.sent.append,
            keys_provider=lambda: keys,
            clock=lambda: self.now,
            first_check_delay=0,
        )


def test_the_service_waits_for_idle_then_restarts_into_the_release(tmp_path, key):
    box = Box(tmp_path, [Release(tmp_path / "r", "1.0.0", key)], keys=[_raw_pub(key)])
    box.idle = False
    box.svc.tick()
    assert box.svc.status_frame()["state"] == "waiting_idle"
    assert box.svc.route_info()["update_available"] is True
    assert box.restarts == []
    box.idle = True
    box.svc.tick()  # first idle poll
    assert box.restarts == []
    box.svc.tick()  # second idle poll in a row
    assert len(box.restarts) == 1 and callable(box.restarts[0])
    assert box.svc.status_frame()["state"] == "restarting"
    # The switch runs after the host stopped.
    assert not box.layout.current.exists()
    box.restarts[0]()
    assert box.installer.trial() == "1.0.0"
    assert box.sent and box.sent[-1]["type"] == STATUS_FRAME


def test_ask_policy_waits_for_the_apps_install(tmp_path, key):
    box = Box(tmp_path, [Release(tmp_path / "r", "1.0.0", key)], keys=[_raw_pub(key)])
    assert box.svc.handle_frame({"type": "host_update", "action": "policy", "policy": "ask"})["policy"] == "ask"
    for _ in range(3):
        box.svc.tick()
    assert box.restarts == []
    assert box.svc.status_frame()["state"] == "available"
    # The frame carries an action word only; anything else in it is ignored.
    box.svc.handle_frame({"type": "host_update", "action": "install", "url": "https://evil.example/x", "version": "9.9.9"})
    box.svc.tick()
    box.svc.tick()
    assert len(box.restarts) == 1
    assert all(u.startswith(DOWNLOAD_PREFIX) for u in box.source.fetched)


def test_unknown_actions_and_policies_are_refused(tmp_path, key):
    box = Box(tmp_path, [], keys=[_raw_pub(key)])
    assert box.svc.handle_frame({"action": "run", "code": "rm -rf /"})["error"] == "unknown action"
    assert "error" in box.svc.handle_frame({"action": "policy", "policy": "never"})


def test_a_cloud_box_always_updates_by_itself(tmp_path, key):
    box = Box(tmp_path, [Release(tmp_path / "r", "1.0.0", key)], keys=[_raw_pub(key)], cloud=True)
    assert "error" in box.svc.handle_frame({"action": "policy", "policy": "ask"})
    assert box.svc.route_info()["policy"] == "auto" and box.svc.route_info()["managed"] is True


def test_a_forged_newer_release_is_skipped_for_a_signed_one(tmp_path, key):
    good = Release(tmp_path / "good", "1.1.0", key)
    forged = Release(tmp_path / "forged", "2.0.0", Ed25519PrivateKey.generate())
    box = Box(tmp_path, [good, forged], keys=[_raw_pub(key)])
    box.svc.tick()
    assert box.svc.route_info()["latest"] == "1.1.0"


def test_placeholder_keys_stop_the_service_before_any_download(tmp_path, key):
    box = Box(tmp_path, [Release(tmp_path / "r", "1.0.0", key)], keys=[])
    box.svc._keys_provider = keys_mod.pinned_keys  # the real, placeholder keys
    box.svc.tick()
    assert box.svc.status_frame()["state"] == "no_keys"
    assert box.source.fetched == [] and box.restarts == []


def test_a_healthy_trial_is_committed(tmp_path, key):
    rel = Release(tmp_path / "r", "1.0.0", key)
    box = Box(tmp_path, [rel], keys=[_raw_pub(key)])
    box.svc.tick(); box.svc.tick()
    box.restarts[0]()
    # The restarted process runs 1.0.0.
    after = Box.__new__(Box)
    after.__dict__.update(box.__dict__)
    after.restarts = []
    svc = HostUpdateService(
        running=Running("release", box.layout, Version(1, 0, 0), SHA),
        installer=box.installer, source=box.source, is_idle=lambda: True,
        relay_state=lambda: False, health_probe=lambda: (True, "ok"),
        request_restart=after.restarts.append, can_restart=True,
        keys_provider=lambda: [_raw_pub(key)], clock=lambda: box.now, first_check_delay=10_000,
    )
    svc.on_boot()
    assert svc.status_frame()["state"] == "checking_health"
    svc.tick()  # relay expected but not connected yet: wait
    assert box.installer.trial() == "1.0.0"
    svc.note_relay_connected()
    svc.tick()
    assert box.installer.trial() is None
    result = svc.status_frame()["last_result"]
    assert result["ok"] is True and result["to"] == "1.0.0"
    assert after.restarts == []


def test_a_sick_trial_is_rolled_back_and_counted(tmp_path, key):
    rel = Release(tmp_path / "r", "1.0.0", key)
    box = Box(tmp_path, [rel], keys=[_raw_pub(key)])
    box.svc.tick(); box.svc.tick()
    box.restarts[0]()
    restarts: list = []
    svc = HostUpdateService(
        running=Running("release", box.layout, Version(1, 0, 0), SHA),
        installer=box.installer, source=box.source, is_idle=lambda: True,
        relay_state=lambda: None, health_probe=lambda: (False, "executor did not start"),
        request_restart=restarts.append, can_restart=True,
        keys_provider=lambda: [_raw_pub(key)], clock=lambda: box.now, first_check_delay=10_000,
    )
    svc.on_boot()
    svc.tick()
    assert restarts == [None]
    assert (box.layout.src / "agents" / "host" / "marker").read_text() == "legacy"
    state = json.loads((box.layout.update_dir / "state.json").read_text())
    assert state["failures"] == {"1.0.0": 1}
    assert state["last_result"]["ok"] is False


def test_a_relay_that_never_comes_back_rolls_back_after_the_timeout(tmp_path, key):
    box = Box(tmp_path, [Release(tmp_path / "r", "1.0.0", key)], keys=[_raw_pub(key)])
    box.svc.tick(); box.svc.tick()
    box.restarts[0]()
    restarts: list = []
    svc = HostUpdateService(
        running=Running("release", box.layout, Version(1, 0, 0), SHA),
        installer=box.installer, source=box.source, is_idle=lambda: True,
        relay_state=lambda: False, health_probe=lambda: (True, "ok"),
        request_restart=restarts.append, can_restart=True,
        keys_provider=lambda: [_raw_pub(key)], clock=lambda: box.now, first_check_delay=10_000,
        health_timeout=60,
    )
    svc.on_boot()
    svc.tick()
    assert restarts == []
    box.now += 61
    svc.tick()
    assert restarts == [None]
    assert "relay" in svc.status_frame()["last_result"]["detail"]


def test_a_version_that_failed_twice_is_not_tried_again(tmp_path, key):
    box = Box(tmp_path, [Release(tmp_path / "r", "1.0.0", key)], keys=[_raw_pub(key)])
    box.svc._store["failures"] = {"1.0.0": 2}
    box.svc.tick(); box.svc.tick()
    assert box.restarts == []
    assert box.svc.status_frame()["state"] == "up_to_date"


def test_the_launcher_guards_rollback_is_reported(tmp_path, key):
    box = Box(tmp_path, [], keys=[_raw_pub(key)])
    box.layout.update_dir.mkdir(parents=True, exist_ok=True)
    (box.layout.update_dir / "guard_rolled_back").write_text("1.5.0\n")
    box.svc.on_boot()
    frame = box.svc.status_frame()
    assert frame["state"] == "rolled_back"
    assert frame["last_result"] == {
        "ok": False, "from": "0.0.0", "to": "1.5.0", "at": 1000, "detail": "the new version did not start",
    }


def test_a_dev_checkout_never_updates(tmp_path):
    svc = build_update_service(
        is_idle=lambda: True, relay_state=lambda: None, health_probe=lambda: (True, ""),
        request_restart=lambda _f: None, notify=None, log=lambda _m: None,
        module_file=str(REPO_ROOT / "agents/host/src/chuk_agents_host/updates/service.py"),
        environ={"INVOCATION_ID": "x"},
    )
    assert svc.route_info()["state"] == "disabled"
    svc.start()
    assert svc._thread is None


def test_the_host_names_the_capability_and_answers_the_frame(tmp_path):
    from test_reprovision import _host

    host, party = _host(tmp_path, attached=True)
    host._updates = build_update_service(
        is_idle=host._update_idle, relay_state=host._update_relay_state,
        health_probe=host._update_health, request_restart=lambda _f: None,
        notify=None, log=lambda _m: None,
        module_file=str(REPO_ROOT / "agents/host/src/chuk_agents_host/updates/service.py"),
        environ={},
    )
    host._on_agent_frame({"type": "agent_list"})
    route = [f for f in party.frames if f.get("type") == "host_route"][-1]
    assert UPDATE_CAPABILITY in route["capabilities"]
    assert route["host_release"]["version"] == "0.0.0"
    answer = host._on_agent_frame({"type": "host_update", "action": "status"})
    assert answer["type"] == STATUS_FRAME and answer["state"] == "disabled"
    assert host._update_idle() is True
    assert host._update_health()[0] is True
    assert RESTART_EXIT_CODE == 75


def test_ci_build_is_reproducible_from_the_owners_checkout(tmp_path):
    """scripts/host_release.py: the same commit gives the same tarball, and the
    tree hash rebuilt from git (what scripts/chuk-release checks) matches."""
    import importlib.util

    spec = importlib.util.spec_from_file_location("hr_test", REPO_ROOT / "scripts" / "host_release.py")
    hr = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(hr)
    sha = hr.commit_of("HEAD")  # once: other agents may commit meanwhile
    a_tar, a_man = hr.build("1.0.0", tmp_path / "a", sha)
    b_tar, b_man = hr.build("1.0.0", tmp_path / "b", sha)
    assert a_tar.read_bytes() == b_tar.read_bytes() and a_man.read_bytes() == b_man.read_bytes()
    rel = hr.load_release()
    m = rel.parse_manifest(a_man.read_bytes())
    assert m.git_sha == sha
    assert rel.tree_hash_of_files(hr.files_at(m.git_sha, rel)) == m.tree_sha256
    rel.verify_tarball(m, a_tar)


# -- review fixes (CHAT-263 security review) --------------------------------------


def test_the_version_floor_survives_a_legacy_swap(tmp_path, key):
    """A replayed old signed release must not install after a bootstrap or
    fleet_patch put a source tree (0.0.0) back in place."""
    box = Box(tmp_path, [Release(tmp_path / "r", "1.2.0", key)], keys=[_raw_pub(key)])
    box.svc._store["max_installed"] = "1.5.0"
    assert box.svc.floor() == Version(1, 5, 0)
    box.svc.tick(); box.svc.tick(); box.svc.tick()
    assert box.restarts == [] and box.svc.status_frame()["state"] == "up_to_date"
    assert box.svc.route_info()["update_available"] is False


def test_a_corrupt_release_json_does_not_lower_the_floor(tmp_path, key):
    layout = _legacy_root(tmp_path)
    layout.update_dir.mkdir(parents=True)
    (layout.update_dir / "state.json").write_text(json.dumps({"max_installed": "2.0.0"}))
    rel_dir = layout.releases / "2.0.0"
    (rel_dir / "agents" / "host").mkdir(parents=True)
    (rel_dir / "release.json").write_text("{garbage")
    running = detect_running(rel_dir / "agents/host/src/chuk_agents_host/updates/x.py")
    assert running.version == UNRELEASED
    box = Box(tmp_path / "b", [Release(tmp_path / "r", "1.9.0", key)], keys=[_raw_pub(key)], running=running)
    box.svc.installer = Installer(layout, run=FakeRunner(), uv="uv")
    box.svc._store = box.svc._load_state()
    assert box.svc.floor() == Version(2, 0, 0)
    box.svc.tick(); box.svc.tick()
    assert box.restarts == []


def test_a_committed_update_raises_the_floor(tmp_path, key):
    box = Box(tmp_path, [Release(tmp_path / "r", "1.0.0", key)], keys=[_raw_pub(key)])
    box.svc.tick(); box.svc.tick()
    box.restarts[0]()
    svc = HostUpdateService(
        running=Running("release", box.layout, Version(1, 0, 0), SHA),
        installer=box.installer, source=box.source, is_idle=lambda: True,
        relay_state=lambda: None, health_probe=lambda: (True, "ok"),
        request_restart=lambda _f: None, can_restart=True,
        keys_provider=lambda: [_raw_pub(key)], clock=lambda: box.now, first_check_delay=10_000,
    )
    svc.on_boot(); svc.tick()
    state = json.loads((box.layout.update_dir / "state.json").read_text())
    assert state["max_installed"] == "1.0.0"


class BadTarSource(FakeSource):
    def fetch_file(self, url, dest, limit):
        super().fetch_file(url, dest, limit)
        data = bytearray(dest.read_bytes())
        data[-5] ^= 0xFF
        dest.write_bytes(bytes(data))


def test_a_bad_tarball_next_to_a_valid_manifest_never_counts(tmp_path, key):
    box = Box(tmp_path, [Release(tmp_path / "r", "1.0.0", key)], keys=[_raw_pub(key)])
    box.svc._source = BadTarSource(box.source.releases)
    for _ in range(3):
        box.svc._force_check = True
        box.svc.tick(); box.svc.tick()
    assert box.restarts == []
    assert box.svc.status_frame()["state"] == "failed"
    assert json.loads((box.layout.update_dir / "state.json").read_text())["failures"] == {}


def test_a_relay_timeout_is_not_a_permanent_failure_and_reset_clears(tmp_path, key):
    box = Box(tmp_path, [Release(tmp_path / "r", "1.0.0", key)], keys=[_raw_pub(key)])
    box.svc.tick(); box.svc.tick()
    box.restarts[0]()
    svc = HostUpdateService(
        running=Running("release", box.layout, Version(1, 0, 0), SHA),
        installer=box.installer, source=box.source, is_idle=lambda: True,
        relay_state=lambda: False, health_probe=lambda: (True, "ok"),
        request_restart=lambda _f: None, can_restart=True,
        keys_provider=lambda: [_raw_pub(key)], clock=lambda: box.now, first_check_delay=10_000,
        health_timeout=1,
    )
    svc.on_boot(); box.now += 2; svc.tick()
    state = json.loads((box.layout.update_dir / "state.json").read_text())
    assert state["last_result"]["ok"] is False and state["failures"] == {}
    svc._store["failures"] = {"1.0.0": 2}
    svc.reset_failures()
    assert json.loads((box.layout.update_dir / "state.json").read_text())["failures"] == {}


def test_ask_approval_is_bound_to_the_version_shown(tmp_path, key):
    first = Release(tmp_path / "r1", "1.0.0", key)
    box = Box(tmp_path, [first], keys=[_raw_pub(key)])
    box.svc.handle_frame({"action": "policy", "policy": "ask"})
    box.svc.tick()
    assert box.svc.route_info()["latest"] == "1.0.0"
    box.svc.handle_frame({"action": "install"})  # the OK is for 1.0.0
    # Before it installs, a newer release shows up.
    box.source.releases.append(Release(tmp_path / "r2", "1.1.0", key))
    box.svc._force_check = True
    box.svc.tick(); box.svc.tick(); box.svc.tick()
    assert box.restarts == []
    assert box.svc.status_frame()["state"] == "available"


def test_only_https_github_hops_are_fetched():
    import httpx

    from chuk_agents_host.updates.source import GitHubReleaseSource, check_hop

    for bad in ("http://github.com/x", "https://evil.example/x", "https://github.com.evil.example/x"):
        with pytest.raises(ReleaseError):
            check_hop(httpx.URL(bad))
    check_hop(httpx.URL("https://objects.githubusercontent.com/x"))

    def redirect(request):
        return httpx.Response(302, headers={"Location": "https://evil.example/steal"})

    src = GitHubReleaseSource(transport=httpx.MockTransport(redirect))
    with pytest.raises(ReleaseError):
        src.candidates()

    def huge(request):
        return httpx.Response(200, content=b"[" + b" " * (3 * 1024 * 1024) + b"]")

    with pytest.raises(ReleaseError):
        GitHubReleaseSource(transport=httpx.MockTransport(huge)).candidates()


def test_the_launcher_quotes_odd_paths(tmp_path):
    root = tmp_path / "my state $HOME `x`"
    _fake_release(root, "1.0.0")
    _fake_release(root, "1.1.0")
    os.symlink("releases/1.1.0", root / "current")
    os.symlink("current", root / "src")
    upd = root / "update"
    upd.mkdir()
    (upd / "trial").write_text("1.1.0\n")
    (upd / "previous").write_text("releases/1.0.0\n")
    launcher = tmp_path / "agents-host"
    launcher.write_text(render_launcher(str(root), str(root / "src/agents/host/.venv/bin/agents-host")) + "\n")
    launcher.chmod(0o755)
    outs = [subprocess.run([str(launcher)], capture_output=True, text=True, timeout=30, check=True).stdout.strip() for _ in range(4)]
    assert outs == ["1.1.0", "1.1.0", "1.1.0", "1.0.0"]


def test_a_complete_release_that_changed_on_disk_is_unpacked_again(tmp_path, key):
    layout = _legacy_root(tmp_path)
    runner = FakeRunner()
    inst = Installer(layout, run=runner, uv="uv")
    rel = Release(tmp_path / "rel", "1.0.0", key)
    m = verify_release(rel.manifest, rel.signature, rel.tarball, keys=[_raw_pub(key)], running=UNRELEASED)
    target = inst.install(m, rel.signature, rel.tarball)
    init = target / "agents/host/src/chuk_agents_host/__init__.py"
    calls = len(runner.calls)
    inst.install(m, rel.signature, rel.tarball)
    assert len(runner.calls) == calls  # untouched: no rebuild
    init.write_text("evil")
    inst.install(m, rel.signature, rel.tarball)
    assert init.read_text() == "1.0.0" and len(runner.calls) > calls


def test_uv_gets_a_minimal_environment(monkeypatch):
    monkeypatch.setenv("UV_INDEX_URL", "https://evil.example/simple")
    monkeypatch.setenv("PIP_INDEX_URL", "https://evil.example/simple")
    monkeypatch.setenv("PATH", "/usr/bin")
    env = Installer._env()
    assert "UV_INDEX_URL" not in env and "PIP_INDEX_URL" not in env
    assert env["PATH"] == "/usr/bin" and env["UV_NO_CONFIG"] == "1"


def test_bootstrap_swap_clears_a_trial(tmp_path):
    state = tmp_path / "state"
    (state / "update").mkdir(parents=True)
    (state / "update" / "trial").write_text("1.0.0\n")
    (state / "update" / "trial_starts").write_text("2\n")
    new = tmp_path / "new"
    new.mkdir()
    script = (REPO_ROOT / "scripts" / "agents-bootstrap.sh").read_text()
    funcs = script[: script.rindex('main "$@"')]
    subprocess.run(
        ["bash", "-c", funcs + f'\ndefaults; swap_in "{state}/src" "{new}"'],
        check=True, timeout=30,
    )
    assert (state / "src").is_dir()
    assert not (state / "update" / "trial").exists() and not (state / "update" / "trial_starts").exists()


# -- the owner's signer (scripts/chuk_release_lib.py) --------------------------------


def _lib():
    import importlib.util

    import sys

    spec = importlib.util.spec_from_file_location("crl_test", REPO_ROOT / "scripts" / "chuk_release_lib.py")
    mod = importlib.util.module_from_spec(spec)
    sys.modules["crl_test"] = mod
    spec.loader.exec_module(mod)
    return mod


def _git(repo: Path, *args: str) -> str:
    env = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.invalid",
               GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.invalid")
    return subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True, text=True, env=env).stdout.strip()


def _keys_py(owner: str, backup: str) -> str:
    return f'PINNED_PUBLIC_KEYS = (\n    ("owner", "{owner}"),\n    ("backup", "{backup}"),\n)\n'


def _commit(repo: Path, files: dict[str, str], msg: str) -> str:
    for path, text in files.items():
        p = repo / path
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text)
    _git(repo, "add", "-A")
    _git(repo, "commit", "-q", "-m", msg)
    return _git(repo, "rev-parse", "HEAD")


@pytest.fixture()
def signer_repo(tmp_path):
    lib = _lib()
    repo = tmp_path / "repo"
    repo.mkdir()
    _git(repo, "init", "-q")
    base = _commit(repo, {lib.KEYS_PY: _keys_py("OWNERKEY=", "BACKUPKEY="), "README": "x"}, "base")
    record = lib.SignedRecord(tmp_path / "signed.json")
    record.add("1.0.0", "host-v1.0.0", base, lib.pinned_keys_at(repo, base))
    return lib, repo, record, base


def test_signer_needs_first_for_the_very_first_release(tmp_path, signer_repo):
    lib, repo, _record, base = signer_repo
    empty = lib.SignedRecord(tmp_path / "none.json")
    with pytest.raises(lib.Refused, match="--first"):
        lib.review(repo, base, "1.0.0", empty, rotate=False, first=False)
    assert lib.review(repo, base, "1.0.0", empty, rotate=False, first=True).warnings


def test_signer_refuses_a_swapped_backup_key(signer_repo):
    lib, repo, record, _base = signer_repo
    sha = _commit(repo, {lib.KEYS_PY: _keys_py("OWNERKEY=", "ATTACKER=")}, "innocent looking")
    with pytest.raises(lib.Refused, match="keys.py changed"):
        lib.review(repo, sha, "1.1.0", record, rotate=False, first=False)
    rv = lib.review(repo, sha, "1.1.0", record, rotate=True, first=False)
    assert rv.key_change and "KEY ROTATION" in rv.warnings[0]


def test_signer_refuses_a_commit_that_does_not_descend(signer_repo):
    lib, repo, record, base = signer_repo
    _git(repo, "checkout", "-q", "--orphan", "other")
    sha = _commit(repo, {lib.KEYS_PY: _keys_py("OWNERKEY=", "BACKUPKEY="), "x": "y"}, "rewritten")
    with pytest.raises(lib.Refused, match="does not descend"):
        lib.review(repo, sha, "1.1.0", record, rotate=False, first=False)


def test_signer_refuses_an_old_version(signer_repo):
    lib, repo, record, base = signer_repo
    with pytest.raises(lib.Refused, match="not newer"):
        lib.review(repo, base, "1.0.0", record, rotate=False, first=False)


def test_signer_flags_sensitive_changes(signer_repo):
    lib, repo, record, _base = signer_repo
    sha = _commit(repo, {
        "agents/host/src/chuk_agents_host/updates/service.py": "x",
        "agents/runtime/uv.lock": "x",
        "agents/runtime/pyproject.toml": "x",
        "scripts/install.sh": "x",
        "scripts/agents-bootstrap.sh": "x",
        "lib/harmless.dart": "x",
    }, "many things")
    rv = lib.review(repo, sha, "1.1.0", record, rotate=False, first=False)
    assert sorted(rv.flagged) == sorted([
        "agents/host/src/chuk_agents_host/updates/service.py",
        "agents/runtime/uv.lock",
        "agents/runtime/pyproject.toml",
        "scripts/install.sh",
        "scripts/agents-bootstrap.sh",
    ])
    assert "many things" in rv.log


def test_signer_key_file_must_be_private(tmp_path):
    lib = _lib()
    key = tmp_path / "k.key"
    key.write_text("x")
    key.chmod(0o644)
    with pytest.raises(lib.Refused, match="readable by others"):
        lib.check_key_file(key)
    key.chmod(0o600)
    lib.check_key_file(key)


def test_signer_install_is_pinned_and_detects_changes(tmp_path):
    lib = _lib()
    opt, bin_dir = tmp_path / "opt", tmp_path / "bin"
    target = lib.install_from(REPO_ROOT, opt, bin_dir)
    assert (opt / "current").resolve() == target.resolve()
    lib.verify_install(target)
    assert lib.diff_text(target, REPO_ROOT) == ""
    assert 'current/chuk-release' in (bin_dir / "chuk-release").read_text()
    (target / "release.py").chmod(0o600)
    (target / "release.py").write_text("# changed\n")
    with pytest.raises(lib.Refused, match="changed after install"):
        lib.verify_install(target)
    assert not lib.is_installed_copy(REPO_ROOT / "scripts", opt)
