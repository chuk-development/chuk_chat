"""DockerEnvironment over the persistent shell channel (CHAT-238), against a
real daemon. Skipped whole when docker is absent.

What must hold: one exec client serves many commands (no ``docker ps`` or
``docker exec`` per command), shell state still travels only through the
snapshot, secrets reach one command, a removed or re-keyed box is validated
again before anything runs in it, a stop/timeout kills the command's whole
process group and leaves a working channel, and a run's end closes it.
"""

from __future__ import annotations

import os
import subprocess
import threading
import time
import uuid

import pytest

from chuk_agents_sandbox import DockerEnvironment, SandboxPolicy, docker_available
from chuk_agents_sandbox.lifecycle import DockerCli

pytestmark = pytest.mark.skipif(
    not docker_available(),
    reason="docker CLI or daemon unavailable in this environment",
)

IMAGE = os.environ.get("AGENTS_TEST_IMAGE", "debian:stable-slim")


class CountingCli(DockerCli):
    """The real CLI, counting the subcommands it runs."""

    def __init__(self) -> None:
        super().__init__()
        self.calls: list[str] = []

    def run(self, *args, timeout=None):
        self.calls.append(args[0] if args else "")
        return super().run(*args, timeout=timeout)


def _agent() -> str:
    return f"pytest-ch-{uuid.uuid4().hex[:10]}"


@pytest.fixture()
def env():
    e = DockerEnvironment(image=IMAGE, agent_id=_agent(), cli=CountingCli())
    try:
        yield e
    finally:
        e.remove()


def _exec_clients(container: str) -> int:
    """How many exec sessions the daemon has open on ``container``."""
    out = subprocess.run(
        ["docker", "inspect", "-f", "{{len .ExecIDs}}", container],
        capture_output=True,
        text=True,
        timeout=30,
    )
    return int(out.stdout.strip() or 0)


def test_many_commands_one_exec_client_no_lookups(env):
    assert env.run("true").ok
    channel = env._channel
    assert channel is not None and channel.alive
    before = list(env._cli.calls)
    for i in range(20):
        assert env.run(f"echo {i}").stdout.strip() == str(i)
    # Not one docker CLI call for 20 commands: no ps, no exec.
    assert env._cli.calls == before
    assert env._channel is channel


def test_state_still_travels_through_the_snapshot_only(env):
    assert env.run("export KEEP=1; myf(){ echo f; }; alias al='echo a'; cd /tmp").ok
    out = env.run('echo "$KEEP"; myf; al; pwd').stdout.split()
    assert out == ["1", "f", "a", "/tmp"]
    # A plain shell variable does not survive (each command is a new bash,
    # exactly as with one docker exec per command).
    env.run("LOCAL_ONLY=x")
    assert env.run('echo "[${LOCAL_ONLY-}]"').stdout.strip() == "[]"


def test_secrets_reach_one_command_and_never_the_snapshot(env):
    out = env.run('echo "$MY_TOKEN"', env={"MY_TOKEN": "s3cr3t"})
    assert out.stdout.strip() == "s3cr3t"
    assert env.run('echo "[${MY_TOKEN-}]"').stdout.strip() == "[]"
    snap = env.run(f"cat {env._snapshot_path}").stdout
    assert "s3cr3t" not in snap


def test_a_removed_box_is_validated_and_rebuilt_before_the_next_command(env):
    assert env.run("touch /tmp/old-box").ok
    first = env.container_id
    subprocess.run(["docker", "rm", "-f", first], capture_output=True, timeout=60)
    # The channel died with the box; the next command looks the box up again.
    deadline = time.monotonic() + 10
    while env._channel is not None and env._channel.alive and time.monotonic() < deadline:
        time.sleep(0.05)
    result = env.run("test -e /tmp/old-box && echo old || echo new")
    assert result.stdout.strip() == "new"
    assert env.container_id != first


def test_a_changed_policy_revalidates_and_rebuilds_the_box():
    current = {"policy": SandboxPolicy()}
    e = DockerEnvironment(
        image=IMAGE, agent_id=_agent(), policy_provider=lambda: current["policy"]
    )
    try:
        assert "eth0" in e.run("ls /sys/class/net").stdout
        first = e.container_id
        current["policy"] = SandboxPolicy(network=False)
        e.begin_run()
        try:
            assert e.run("ls /sys/class/net").stdout.split() == ["lo"]
            assert e.container_id != first
        finally:
            e.end_run()
    finally:
        e.remove()


def test_timeout_kills_the_whole_group_and_keeps_the_channel(env):
    env.run("true")
    channel = env._channel
    result = env.run("echo partial; sleep 60 & sleep 60", timeout=2)
    assert result.timed_out is True and result.exit_code == -9
    assert "partial" in result.stdout
    # Both sleeps were in the command's process group: none is left.
    left = env.run("for p in /proc/[0-9]*; do tr '\\0' ' ' < $p/cmdline 2>/dev/null; echo; done")
    assert "sleep 60" not in left.stdout
    assert env._channel is channel and channel.alive


def test_cancel_returns_fast_kills_the_tree_and_keeps_the_channel(env):
    env.run("true")
    channel = env._channel
    outcome: dict = {}

    def work():
        outcome["r"] = env.run("touch /tmp/started; sleep 90 & sleep 90", timeout=180)

    worker = threading.Thread(target=work, daemon=True)
    worker.start()
    container = env.container_id
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline:
        probe = subprocess.run(
            ["docker", "exec", container, "test", "-e", "/tmp/started"],
            capture_output=True,
            timeout=30,
        )
        if probe.returncode == 0:
            break
        time.sleep(0.05)
    start = time.monotonic()
    env.cancel()
    worker.join(20)
    assert not worker.is_alive(), "run() never returned after the cancel"
    assert time.monotonic() - start < 10
    assert outcome["r"].exit_code == -9
    left = env.run("for p in /proc/[0-9]*; do tr '\\0' ' ' < $p/cmdline 2>/dev/null; echo; done")
    assert "sleep 90" not in left.stdout
    assert env._channel is channel and channel.alive
    assert env.run("echo alive").stdout.strip() == "alive"


def test_end_of_the_last_run_closes_the_channel(env):
    env.begin_run()
    env.run("true")
    channel = env._channel
    assert channel is not None and channel.alive
    env.begin_run()  # a second run on the same box (a room turn)
    env.end_run()
    assert env._channel is channel and channel.alive
    env.end_run()
    assert env._channel is None and not channel.alive
    # The next command opens a fresh one.
    assert env.run("echo again").stdout.strip() == "again"
    assert env._channel is not None and env._channel is not channel


def test_a_second_caller_while_the_channel_is_busy_runs_one_shot(env):
    env.run("true")
    results: dict = {}

    def slow():
        results["slow"] = env.run("sleep 1.5; echo slow")

    t = threading.Thread(target=slow, daemon=True)
    t.start()
    time.sleep(0.4)
    quick = env.run("echo quick")
    t.join(30)
    assert quick.stdout.strip() == "quick"
    assert results["slow"].stdout.strip() == "slow"


def test_channel_off_switch_runs_one_shot(monkeypatch):
    monkeypatch.setenv("AGENTS_SANDBOX_CHANNEL", "0")
    e = DockerEnvironment(image=IMAGE, agent_id=_agent(), cli=CountingCli())
    try:
        assert e.run("echo a").stdout.strip() == "a"
        assert e.run("echo b").stdout.strip() == "b"
        assert e._channel is None
        # One-shot: every command looks the box up again.
        assert e._cli.calls.count("ps") >= 4
    finally:
        e.remove()


def _agent_image_present() -> bool:
    out = subprocess.run(
        ["docker", "image", "inspect", "agents-base:latest"], capture_output=True, timeout=30
    )
    return out.returncode == 0


@pytest.mark.skipif(not _agent_image_present(), reason="agents-base:latest is not built here")
def test_stop_works_as_the_box_user_when_root_has_no_kill_capability(tmp_path):
    """With sudo off the box drops CAP_KILL: root may not signal the agent
    user's processes, so the stop runs as that user."""
    e = DockerEnvironment(
        image="agents-base:latest",
        agent_id=_agent(),
        workdir=str(tmp_path / "ws"),
        policy=SandboxPolicy(sudo=False),
    )
    try:
        assert e.run("whoami").stdout.strip() == "agents"
        outcome: dict = {}

        def work():
            outcome["r"] = e.run("sleep 77 & sleep 77", timeout=180)

        worker = threading.Thread(target=work, daemon=True)
        worker.start()
        time.sleep(1.0)
        start = time.monotonic()
        e.cancel()
        worker.join(20)
        assert not worker.is_alive()
        assert time.monotonic() - start < 10
        assert outcome["r"].exit_code == -9
        left = e.run("for p in /proc/[0-9]*; do tr '\\0' ' ' < $p/cmdline 2>/dev/null; echo; done")
        assert "sleep 77" not in left.stdout
    finally:
        e.remove()
