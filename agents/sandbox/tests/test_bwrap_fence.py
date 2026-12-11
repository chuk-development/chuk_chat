"""CHAT-290: the native (bwrap) sandbox hides the host's state and keeps
background processes alive like the docker box.

The tests that run commands need a working ``bwrap`` (user namespaces); they
are skipped where it cannot run. They build a fake host home with the files
the real host keeps (device key, account token, vault, pairing, databases)
and prove that a command cannot read them, cannot see the host's token
environment variables, and that a background job and a tmux session outlive
the call that started them.
"""

from __future__ import annotations

import os
import shutil
import threading
import time

import pytest

from chuk_agents_sandbox import LocalEnvironment, SandboxPolicy, bwrap as bw

STATE_FILES = (
    "host_device.key",
    "account.json",
    "secrets.enc",
    "paired.json",
    "executor-state.db",
    "roster.db",
)
TOKEN = "tok-CHAT290-do-not-leak"

needs_bwrap = pytest.mark.skipif(
    not bw.bwrap_usable(), reason="bwrap cannot create namespaces here"
)


# -- argv (no bwrap needed) ------------------------------------------------ #


def test_argv_hides_home_and_state_then_binds_back(tmp_path):
    home = tmp_path / "home"
    state = home / ".local/share/chuk-agents"
    ws = state / "agents" / "a"
    (home / "venv").mkdir(parents=True)
    (home / ".local/bin").mkdir(parents=True)
    ws.mkdir(parents=True)
    outside = tmp_path / "state-elsewhere"
    outside.mkdir()
    token_file = tmp_path / "token.txt"
    token_file.write_text("x")
    agent_home = tmp_path / "agent-home"
    agent_home.mkdir()
    argv = bw.wrap_argv(
        ["true"], binary="bwrap", workspace=str(ws), session_dir=str(tmp_path / "s"),
        private_tmp=str(tmp_path / "s/tmp"), hidden=[str(home), str(state), str(outside), str(token_file), "/", "/usr"],
        home=str(home), agent_home=str(agent_home),
    )
    joined = " ".join(argv)

    def at(*part: str) -> int:
        needle = " ".join(part)
        assert needle in joined, needle
        return joined.index(needle)

    hide_home = at("--tmpfs", str(home))
    # The state home is under the hidden home: covered once, not twice.
    assert f"--tmpfs {state}" not in joined
    at("--tmpfs", str(outside))
    at("--ro-bind", "/dev/null", str(token_file))
    # A system directory is never covered.
    assert "--tmpfs / " not in joined and "--tmpfs /usr" not in joined
    own_home = at("--bind", str(agent_home), str(home))
    tool = at("--ro-bind", str(home / "venv"), str(home / "venv"))
    workspace = at("--bind", str(ws), str(ws))
    assert hide_home < own_home < tool < workspace
    assert "--unshare-pid" in argv and "--unshare-ipc" in argv


def test_default_hidden_paths_cover_moved_state(monkeypatch, tmp_path):
    monkeypatch.setenv("HOME", str(tmp_path / "h"))
    monkeypatch.setenv("AGENTS_HOME", str(tmp_path / "srv-state"))
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "cfg"))
    monkeypatch.setenv("XDG_RUNTIME_DIR", str(tmp_path / "run"))
    monkeypatch.setenv(bw.HIDE_ENV_VAR, str(tmp_path / "extra"))
    paths = bw.default_hidden_paths()
    for p in ("h", "srv-state", "cfg/chuk-agents", "run", "extra"):
        assert str(tmp_path / p) in paths


def test_agent_home_env_puts_own_installs_first():
    env = bw.agent_home_env("/home/a", "/usr/bin:/bin")
    assert env["PATH"].startswith("/home/a/.agent/bin:/home/a/.agent/venv/bin:")
    assert env["PATH"].endswith(":/usr/bin:/bin")
    assert env["VIRTUAL_ENV"] == "/home/a/.agent/venv"
    assert env["UV_TOOL_BIN_DIR"] == "/home/a/.agent/bin"
    assert env["NPM_CONFIG_PREFIX"] == "/home/a/.agent/npm"


# -- real bwrap ------------------------------------------------------------- #


@pytest.fixture()
def host(tmp_path, monkeypatch):
    """A fake host: its home with the state home inside, a state home moved
    elsewhere, a config dir, token env vars, and one agent's workspace."""
    home = tmp_path / "home"
    state = home / ".local/share/chuk-agents"
    moved = tmp_path / "var-lib-state"
    for d in (state, moved, home / ".config/chuk-agents", home / "venv/bin"):
        d.mkdir(parents=True)
    for root in (state, moved):
        for name in STATE_FILES:
            (root / name).write_text(TOKEN)
    (home / ".config/chuk-agents/host.env").write_text(f"AGENTS_TOKEN={TOKEN}\n")
    (home / ".ssh").mkdir()
    (home / ".ssh/id_ed25519").write_text(TOKEN)
    workspace = state / "agents" / "main"
    workspace.mkdir(parents=True)
    tmp = tmp_path / "tmp"
    tmp.mkdir()
    monkeypatch.setenv("HOME", str(home))
    monkeypatch.setenv("TMPDIR", str(tmp))
    monkeypatch.setattr("tempfile.tempdir", None)
    monkeypatch.setenv("AGENTS_HOME", str(moved))
    # What a host process may carry in its environment.
    monkeypatch.setenv("AGENTS_ACCOUNT_TOKEN", TOKEN)
    monkeypatch.setenv("SUPABASE_ACCESS_TOKEN", TOKEN)
    monkeypatch.setenv("OPENAI_API_KEY", TOKEN)
    monkeypatch.setenv("CHUK_DEVICE_SEED", TOKEN)
    monkeypatch.setenv("COWORK_SECRET", TOKEN)
    return {"home": home, "state": state, "moved": moved, "workspace": workspace,
            "agent_home": tmp_path / "agent-home"}


def _env(host, **kw) -> LocalEnvironment:
    kw.setdefault("home_dir", str(host["agent_home"]))
    return LocalEnvironment(workdir=str(host["workspace"]), isolation="bwrap", **kw)


@needs_bwrap
def test_command_cannot_read_host_state_or_token(host):
    env = _env(host)
    try:
        assert env.isolated
        targets = [host["state"] / n for n in STATE_FILES]
        targets += [host["moved"] / n for n in STATE_FILES]
        targets += [host["home"] / ".config/chuk-agents/host.env", host["home"] / ".ssh/id_ed25519"]
        script = "; ".join(f"cat {t} 2>/dev/null" for t in targets)
        script += f"; grep -rs {TOKEN} {host['home']} {host['moved']} /proc/*/environ 2>/dev/null"
        script += f"; cat /proc/{os.getpid()}/root{host['state']}/account.json 2>/dev/null"
        script += f"; cat /proc/{os.getpid()}/environ 2>/dev/null"
        script += "; echo END"
        result = env.run(script)
        assert TOKEN not in result.stdout + result.stderr
        assert result.stdout.strip().endswith("END")
        # The listing of the state home shows only the way to the workspace.
        listing = env.run(f"ls -A {host['state']}; ls -A {host['moved']} | wc -l").stdout.split()
        assert listing == ["agents", "0"]
        # The workspace itself is the agent's: readable and writable.
        assert env.run("echo hi > f.txt && cat f.txt").stdout.strip() == "hi"
        assert (host["workspace"] / "f.txt").read_text() == "hi\n"
    finally:
        env.cleanup()


@needs_bwrap
def test_command_sees_no_token_env_vars(host):
    env = _env(host)
    try:
        out = env.run("env; echo ---; cat /proc/1/environ /proc/2/environ 2>/dev/null | tr '\\0' '\\n'").stdout
        assert TOKEN not in out
        for name in ("AGENTS_ACCOUNT_TOKEN", "SUPABASE_ACCESS_TOKEN", "OPENAI_API_KEY",
                     "CHUK_DEVICE_SEED", "COWORK_SECRET"):
            assert name not in out
        # A secret the user granted still reaches its one command, and only it.
        granted = env.run("echo ${GRANTED:-none}", env={"GRANTED": "yes"}).stdout.strip()
        assert granted == "yes"
        assert env.run("echo ${GRANTED:-none}").stdout.strip() == "none"
    finally:
        env.cleanup()


@needs_bwrap
def test_background_job_survives_the_call(host):
    env = _env(host)
    try:
        started = time.monotonic()
        out = env.run(
            "setsid bash -c 'sleep 1.5; echo done > bg.txt; sleep 300' </dev/null >/dev/null 2>&1 & echo $!"
        )
        assert time.monotonic() - started < 5
        pid = out.stdout.strip()
        assert pid.isdigit()
        deadline = time.monotonic() + 15
        while not (host["workspace"] / "bg.txt").exists() and time.monotonic() < deadline:
            time.sleep(0.1)
        assert (host["workspace"] / "bg.txt").read_text() == "done\n"
        # A later call shares the PID namespace: the job is alive and visible.
        assert env.run(f"kill -0 {pid} && echo alive").stdout.strip() == "alive"
        assert env.run(f"kill {pid}; sleep 0.3; kill -0 {pid} 2>/dev/null || echo gone").stdout.strip() == "gone"
    finally:
        env.cleanup()


@needs_bwrap
@pytest.mark.skipif(shutil.which("tmux") is None, reason="tmux is not installed")
def test_tmux_session_survives_the_call(host):
    env = _env(host)
    try:
        assert env.run("tmux new-session -d -s t1 'sleep 300' && echo ok").stdout.strip() == "ok"
        assert "t1" in env.run("tmux ls").stdout
        assert env.run("tmux kill-server; echo ok").stdout.strip() == "ok"
    finally:
        env.cleanup()


@needs_bwrap
def test_cleanup_ends_the_jobs(host):
    env = _env(host)
    marker = host["workspace"] / "late.txt"
    env.run("setsid bash -c 'sleep 2; echo late > late.txt' </dev/null >/dev/null 2>&1 &")
    env.cleanup()
    time.sleep(3)
    assert not marker.exists()


@needs_bwrap
def test_home_is_writable_persistent_and_tools_read_only(host):
    env = _env(host)
    try:
        r = env.run("mkdir -p ~/.config/tool && echo v > ~/.config/tool/c && cat ~/.config/tool/c")
        assert r.stdout.strip() == "v"
        bad = env.run("touch ~/venv/bin/evil 2>&1 || echo ro")
        assert bad.stdout.strip().endswith("ro")
        assert not (host["home"] / "venv/bin/evil").exists()
        assert env.run("echo $TMPDIR").stdout.strip() == "/tmp"
    finally:
        env.cleanup()
    again = _env(host)
    try:
        assert again.run("cat ~/.config/tool/c").stdout.strip() == "v"
    finally:
        again.cleanup()
    # On the host it is the agent's own directory, not the real home.
    assert (host["agent_home"] / ".config/tool/c").read_text() == "v\n"
    assert not (host["home"] / ".config/tool").exists()


@needs_bwrap
def test_timeout_and_cancel_kill_the_command(host):
    env = _env(host)
    try:
        env.run("true")
        r = env.run("echo part; sleep 60", timeout=1)
        assert r.timed_out and r.exit_code == -9 and "part" in r.stdout
        done: dict = {}

        def worker() -> None:
            done["r"] = env.run("sleep 60")

        t = threading.Thread(target=worker)
        t.start()
        time.sleep(0.5)
        env.cancel()
        t.join(15)
        assert not t.is_alive() and done["r"].exit_code == -9
        assert env.run("echo after").stdout.strip() == "after"
    finally:
        env.cleanup()


@needs_bwrap
def test_network_off_holds_and_escalation_stays_one_call(host):
    """The approval gate (CHAT-224) is unchanged: the agent's own commands
    run without network; one approved call gets it, the next does not."""
    env = _env(host, policy=SandboxPolicy(network=False))
    try:
        count = "grep -c : /proc/net/dev"
        own = int(env.run(count).stdout.strip())
        widened = env.run_escalated(count, grant=("network",))
        assert int(widened.stdout.strip()) >= own
        assert own == 1  # only lo
        assert int(env.run(count).stdout.strip()) == 1
    finally:
        env.cleanup()


@needs_bwrap
def test_parallel_commands_share_one_namespace(host):
    env = _env(host)
    try:
        env.run("true")
        results: list = []

        def worker(i: int) -> None:
            results.append(env.run(f"sleep 0.5; readlink /proc/self/ns/pid; echo {i}").stdout.split()[0])

        threads = [threading.Thread(target=worker, args=(i,)) for i in range(3)]
        for t in threads:
            t.start()
        for t in threads:
            t.join(15)
        assert len(results) == 3 and len(set(results)) == 1
    finally:
        env.cleanup()


# -- the probe says why (CHAT-290 follow-up) -------------------------------- #

PROC_ERR = b"bwrap: Can't mount proc on /newroot/proc: Operation not permitted\n"


def test_refused_command_carries_bwraps_own_message(monkeypatch, tmp_path):
    """On the cloud box the probe failed only inside the service (systemd's
    ProtectKernelTunables). The refusal must name the real reason."""
    import subprocess

    bw.reset_probe()
    monkeypatch.setattr(bw, "_warned", False)
    monkeypatch.setattr(bw, "bwrap_binary", lambda: "/usr/bin/bwrap")
    monkeypatch.setattr(
        bw.subprocess, "run",
        lambda argv, **kw: subprocess.CompletedProcess(argv, 1, b"", PROC_ERR),
    )
    try:
        assert bw.bwrap_usable() is False
        assert "Can't mount proc on /newroot/proc" in bw.probe_error()
        assert "ProtectKernelTunables" in bw.probe_error()
        env = LocalEnvironment(workdir=str(tmp_path / "ws"), isolation="bwrap")
        try:
            result = env.run("echo ok")
            assert result.exit_code == 126
            assert "bwrap said: bwrap: Can't mount proc" in result.stderr
        finally:
            env.cleanup()
    finally:
        bw.reset_probe()


def test_probe_error_names_a_missing_binary_and_a_timeout(monkeypatch):
    import subprocess

    bw.reset_probe()
    monkeypatch.setattr(bw, "bwrap_binary", lambda: None)
    try:
        assert bw.bwrap_usable() is False
        assert "not installed" in bw.probe_error()
        bw.reset_probe()
        monkeypatch.setattr(bw, "bwrap_binary", lambda: "/usr/bin/bwrap")

        def slow(argv, **kw):
            raise subprocess.TimeoutExpired(argv, kw["timeout"])

        monkeypatch.setattr(bw.subprocess, "run", slow)
        assert bw.bwrap_usable() is False
        assert "did not finish" in bw.probe_error()
    finally:
        bw.reset_probe()
