"""scripts/install.sh modes: native (default) and --docker (CHAT-282).

Every run gets its own HOME. The flags that would reach the machine are off
(``--no-runtime``, ``--no-env``, ``--no-service``), so nothing here touches
docker, uv, systemd or the network.
"""

from __future__ import annotations

import os
import re
import subprocess
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parents[3]
INSTALL_SH = REPO_ROOT / "scripts" / "install.sh"
BOOTSTRAP = REPO_ROOT / "scripts" / "agents-bootstrap.sh"
TOOLSET_INSTALL = REPO_ROOT / "scripts" / "agents-toolset-install.sh"
SYSTEM_UNIT = REPO_ROOT / "scripts" / "chuk-agents-host.service"

SAFE_FLAGS = ["--no-runtime", "--no-env", "--no-service"]
LEAKED = (
    "AGENTS_HOME",
    "COWORK_HOME",
    "XDG_DATA_HOME",
    "AGENTS_SANDBOX_IMAGE",
    "AGENTS_SANDBOX_KIND",
    "AGENTS_RUNTIME",
    "AGENTS_LOCAL_ISOLATION",
)

pytestmark = pytest.mark.skipif(os.geteuid() == 0, reason="these tests run as a normal user")


def _env(home: Path, **extra: str) -> dict[str, str]:
    env = dict(os.environ)
    for key in LEAKED:
        env.pop(key, None)
    env["HOME"] = str(home)
    env["XDG_CONFIG_HOME"] = str(home / ".config")
    env.update(extra)
    return env


def run(script: Path, home: Path, *args: str, **extra: str) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["bash", str(script), *args],
        capture_output=True,
        text=True,
        timeout=180,
        env=_env(home, **extra),
        cwd=str(home),
    )


@pytest.fixture()
def home(tmp_path) -> Path:
    h = tmp_path / "home"
    (h / ".config").mkdir(parents=True)
    return h


def unit(home: Path) -> str:
    return (home / ".config" / "systemd" / "user" / "agents-manager.service").read_text(encoding="utf-8")


def service_lines(home: Path) -> list[str]:
    return [
        line
        for line in unit(home).split("[Service]")[1].splitlines()
        if line.strip() and not line.startswith("#")
    ]


# ------------------------------------------------------------ mode selection


def test_no_flag_is_native(home):
    proc = run(INSTALL_SH, home, *SAFE_FLAGS)
    assert proc.returncode == 0, proc.stderr
    assert "mode: native (default)" in proc.stdout
    text = unit(home)
    assert "--sandbox local" in text
    assert "--sandbox docker" not in text
    env_line = next(line for line in service_lines(home) if "AGENTS_LOCAL_ISOLATION" in line)
    assert env_line.startswith("Environment=AGENTS_LOCAL_ISOLATION=bwrap ")
    assert '"PATH=%h/venv/bin:%h/.local/bin:' in env_line
    assert "container runtime: not needed (native)" in proc.stdout


def test_native_needs_no_container_runtime(home):
    """Native skips the runtime check even without --no-runtime."""
    proc = run(INSTALL_SH, home, "--no-env", "--no-service", AGENTS_RUNTIME="definitely-not-a-real-binary")
    assert proc.returncode == 0, proc.stderr
    assert "no container runtime found" not in proc.stderr


def test_docker_flag(home):
    proc = run(INSTALL_SH, home, "--docker", *SAFE_FLAGS)
    assert proc.returncode == 0, proc.stderr
    assert "mode: docker (flag)" in proc.stdout
    text = unit(home)
    assert "--sandbox docker" in text
    assert "AGENTS_SANDBOX_IMAGE=agents-browser:latest" in text
    assert not any("AGENTS_LOCAL_ISOLATION" in line for line in service_lines(home))


def test_docker_without_the_browser_image_uses_the_base(home):
    run(INSTALL_SH, home, "--docker", "--no-browser-image", *SAFE_FLAGS)
    assert "AGENTS_SANDBOX_IMAGE=agents-base:latest" in unit(home)


def test_docker_tag_wins(home):
    run(INSTALL_SH, home, "--docker", "--tag", "mine:1", *SAFE_FLAGS)
    assert "AGENTS_SANDBOX_IMAGE=mine:1" in unit(home)


def test_the_environment_variable_selects_the_mode(home):
    proc = run(INSTALL_SH, home, *SAFE_FLAGS, AGENTS_SANDBOX_KIND="docker")
    assert "mode: docker (AGENTS_SANDBOX_KIND)" in proc.stdout
    assert "--sandbox docker" in unit(home)


def test_a_docker_only_option_selects_docker(home):
    proc = run(INSTALL_SH, home, "--runtime", "definitely-not-a-real-binary", "--no-env", "--no-service")
    assert proc.returncode == 1
    assert "no container runtime found" in proc.stderr


def test_the_old_sandbox_flag_still_works(home):
    run(INSTALL_SH, home, "--sandbox", "docker", *SAFE_FLAGS)
    assert "--sandbox docker" in unit(home)
    run(INSTALL_SH, home, "--sandbox", "local", *SAFE_FLAGS)
    assert "--sandbox local" in unit(home)


def test_a_rerun_without_a_flag_keeps_docker(home):
    """The owner's PC: an update or the bootstrap runs install.sh again with
    no mode flag. It must stay docker."""
    run(INSTALL_SH, home, "--docker", *SAFE_FLAGS)
    before = unit(home)
    proc = run(INSTALL_SH, home, *SAFE_FLAGS)
    assert proc.returncode == 0, proc.stderr
    assert "mode: docker (kept from" in proc.stdout
    assert unit(home) == before


def test_a_rerun_without_a_flag_keeps_native(home):
    run(INSTALL_SH, home, *SAFE_FLAGS)
    proc = run(INSTALL_SH, home, *SAFE_FLAGS)
    assert "mode: native (kept from" in proc.stdout


def test_native_flag_changes_a_docker_install(home):
    run(INSTALL_SH, home, "--docker", *SAFE_FLAGS)
    run(INSTALL_SH, home, "--native", *SAFE_FLAGS)
    assert "--sandbox local" in unit(home)


@pytest.mark.parametrize("isolation", ["auto", "none"])
def test_isolation_flag(home, isolation):
    run(INSTALL_SH, home, "--isolation", isolation, *SAFE_FLAGS)
    assert f"Environment=AGENTS_LOCAL_ISOLATION={isolation} " in unit(home)


@pytest.mark.parametrize(
    "args",
    [
        ("--isolation", "chroot"),
        ("--agent-user", "Root;rm"),
        ("--sandbox", "vm"),
    ],
)
def test_bad_values_are_refused_before_anything_changes(home, args):
    proc = run(INSTALL_SH, home, *args, *SAFE_FLAGS)
    assert proc.returncode == 2
    assert not (home / ".local").exists()


def test_help_names_both_modes():
    proc = subprocess.run(["bash", str(INSTALL_SH), "--help"], capture_output=True, text=True, timeout=30)
    assert proc.returncode == 0
    assert "--docker" in proc.stdout
    assert "native" in proc.stdout
    assert "--agent-user" in proc.stdout


# --------------------------------------------------------- the toolset step


def test_no_env_skips_the_toolset(home):
    proc = run(INSTALL_SH, home, *SAFE_FLAGS)
    assert "[5/6] toolset" in proc.stdout
    assert "skipped (--no-env)" in proc.stdout.split("[5/6]")[1].split("[6/6]")[0]


def test_docker_mode_has_the_toolset_in_the_image(home):
    proc = run(INSTALL_SH, home, "--docker", *SAFE_FLAGS)
    assert "in the image (step 2)" in proc.stdout.split("[5/6]")[1].split("[6/6]")[0]


def test_toolset_user_dry_run_changes_nothing(home):
    before = sorted(home.rglob("*"))
    proc = run(TOOLSET_INSTALL, home, "--user", "--dry-run")
    assert proc.returncode == 0, proc.stderr + proc.stdout
    assert sorted(home.rglob("*")) == before
    assert "would" in proc.stdout


def test_toolset_system_refuses_a_normal_user(home):
    proc = run(TOOLSET_INSTALL, home, "--system")
    assert proc.returncode == 2
    assert "must run as root" in proc.stderr


def test_toolset_installer_rejects_unknown_input(home):
    assert run(TOOLSET_INSTALL, home).returncode == 2
    assert run(TOOLSET_INSTALL, home, "--user", "--mode", "vm").returncode == 2


# ---------------------------------------------------------- the system unit


def test_system_unit_runs_the_agent_user_never_root():
    text = SYSTEM_UNIT.read_text(encoding="utf-8")
    service = text.split("[Service]")[1]
    assert "User=@USER@" in service
    assert "Group=@USER@" in service
    assert not re.search(r"^User=root", service, re.M)
    assert "--sandbox local" in service
    assert "AGENTS_LOCAL_ISOLATION=@ISOLATION@" in service
    assert "Restart=always" in service


def test_install_sh_substitutes_every_system_unit_placeholder():
    script = INSTALL_SH.read_text(encoding="utf-8")
    directives = [
        line
        for line in SYSTEM_UNIT.read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.lstrip().startswith("#")
    ]
    placeholders = set(re.findall(r"@[A-Z_]+@", "\n".join(directives)))
    assert placeholders == {"@USER@", "@HOME@", "@ISOLATION@"}
    for placeholder in placeholders:
        assert placeholder in script


def _fake_root_works() -> bool:
    try:
        done = subprocess.run(["unshare", "-r", "id", "-u"], capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.SubprocessError):
        return False
    return done.returncode == 0 and done.stdout.strip() == "0"


fake_root = pytest.mark.skipif(not _fake_root_works(), reason="no user namespaces (unshare -r)")


def run_as_fake_root(home: Path, *args: str) -> subprocess.CompletedProcess:
    """install.sh as uid 0 in a user namespace. Only --dry-run: a fake root
    cannot change the machine, and the dry run must not try."""
    return subprocess.run(
        ["unshare", "-r", "bash", str(INSTALL_SH), "--dry-run", *args],
        capture_output=True,
        text=True,
        timeout=180,
        env=_env(home),
        cwd=str(home),
    )


@fake_root
def test_root_native_plans_an_unprivileged_user_and_a_system_unit(home):
    proc = run_as_fake_root(home, "--no-service", "--agent-user", "chuk-agent-test-282")
    assert proc.returncode == 0, proc.stderr + proc.stdout
    out = proc.stdout
    assert "the agent runs as user chuk-agent-test-282, never as root" in out
    assert "useradd --create-home --shell /bin/bash --user-group chuk-agent-test-282" in out
    assert "--system" in out or "apt-get install" in out
    assert "install.sh --native --no-service --no-tools --isolation bwrap" in out
    assert "would write: /etc/systemd/system/chuk-agents-host.service" in out
    assert "agents-host connect --no-service" in out
    assert not (home / ".local").exists()


@fake_root
def test_root_native_refuses_a_privileged_agent_user(home):
    """A user in sudo/docker/... must not run the agent. ``root`` is always
    in the group ``root``, so it is the sure case here."""
    proc = run_as_fake_root(home, "--no-service", "--no-env", "--agent-user", "root")
    assert proc.returncode != 0
    assert "privileged group" in proc.stderr or "is root" in proc.stderr


@fake_root
def test_root_native_refuses_a_state_dir(home):
    proc = run_as_fake_root(home, "--no-service", "--prefix", str(home / "x"))
    assert proc.returncode != 0
    assert "--prefix is for a user install" in proc.stderr


# ------------------------------------------------------------- the bootstrap


def test_bootstrap_passes_the_docker_flag(home):
    env = {"AGENTS_HOME": str(home / "state")}
    proc = run(BOOTSTRAP, home, "--source", str(REPO_ROOT), "--no-connect", "--docker", *SAFE_FLAGS, **env)
    assert proc.returncode == 0, proc.stderr
    assert "--sandbox docker" in unit(home)


def test_bootstrap_default_is_native(home):
    env = {"AGENTS_HOME": str(home / "state")}
    proc = run(BOOTSTRAP, home, "--source", str(REPO_ROOT), "--no-connect", *SAFE_FLAGS, **env)
    assert proc.returncode == 0, proc.stderr
    assert "--sandbox local" in unit(home)
    # The release tree carries the list, so a native install can read it.
    assert (home / "state" / "src" / "agents" / "toolset.toml").is_file()
    assert (home / "state" / "src" / "scripts" / "agents-toolset-install.sh").is_file()
