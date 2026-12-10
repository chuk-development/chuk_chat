"""The foreground command path after CHAT-238.

One sandbox call per command, no sleep poll, the job a forked subshell that
leads its own process group, and the adoption semantics unchanged (the same
process goes on; the 24 h cap now armed at adoption).
"""

from __future__ import annotations

import json
import os
import statistics
import time

import pytest

from chuk_agents_runtime import LocalEnvironment
from chuk_agents_runtime.shell_tools import JobManager


class CountingEnv(LocalEnvironment):
    def __init__(self) -> None:
        super().__init__()
        self.calls = 0

    def run_bash(self, cmd, *, timeout=120, internal=False, env=None):
        self.calls += 1
        return super().run_bash(cmd, timeout=timeout, internal=internal, env=env)


@pytest.fixture()
def jobs(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    return JobManager(CountingEnv(), workspace=str(tmp_path))


def test_one_sandbox_call_per_command(jobs):
    out = jobs.run_foreground("echo out; echo err >&2; exit 3", timeout=30)
    result = out["result"]
    assert (result.exit_code, result.stdout, result.stderr) == (3, "out\n", "err\n")
    assert jobs.env.calls == 1


def test_no_sleep_poll_on_the_wait(jobs):
    """The old wait slept 50 ms before its first look at the exit file, so no
    command took less. The wake-up pipe ends the wait when the job ends."""
    jobs.run_foreground("true", timeout=30)
    times = []
    for _ in range(9):
        start = time.monotonic()
        assert jobs.run_foreground("true", timeout=30)["result"].exit_code == 0
        times.append(time.monotonic() - start)
    assert statistics.median(times) < 0.045, times


def test_exec_in_the_command_still_reports_its_exit_code(jobs):
    out = jobs.run_foreground("exec sh -c 'echo replaced; exit 5'", timeout=30)
    assert out["finished"] is True
    assert out["result"].exit_code == 5 and out["result"].stdout == "replaced\n"


def test_a_syntax_error_is_the_commands_failure_not_the_callers(jobs):
    out = jobs.run_foreground('echo "unterminated', timeout=30)
    assert out["finished"] is True and out["result"].exit_code == 2
    assert jobs.run_foreground("echo fine", timeout=30)["result"].stdout == "fine\n"


def test_no_job_control_notice_reaches_the_output(jobs):
    out = jobs.run_foreground("sleep 0.2; true", timeout=30)
    assert out["result"].stderr == "" and out["result"].stdout == ""


def test_the_adopted_job_leads_its_own_process_group(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    jobs = JobManager(LocalEnvironment(), workspace=str(tmp_path))
    moved = jobs.run_foreground("sleep 3", timeout=1)
    assert moved["moved"] is True
    pid = int((tmp_path / ".agents/jobs" / f"{moved['job_id']}.pid").read_text())
    assert os.getpgid(pid) == pid
    assert jobs.cancel(moved["job_id"])["state"] == "cancelled"


def test_the_cap_ends_an_adopted_job_and_reports_it(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    jobs = JobManager(
        LocalEnvironment(), workspace=str(tmp_path), session_key="thread-cap", timeout_s=3
    )
    moved = jobs.run_foreground("echo begun; sleep 60", timeout=1)
    assert moved["moved"] is True
    job_id = moved["job_id"]
    jobs_dir = tmp_path / ".agents/jobs"
    pid = int((jobs_dir / f"{job_id}.pid").read_text())
    triggers = tmp_path / ".agents/automations/triggers.jsonl"
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline and not (
        triggers.exists() and job_id in triggers.read_text()
    ):
        time.sleep(0.1)
    line = next(
        json.loads(raw) for raw in triggers.read_text().splitlines() if job_id in raw
    )
    assert line["exit_code"] == 124 and line["timed_out"] is True
    assert line["session_key"] == "thread-cap"
    assert (jobs_dir / f"{job_id}.exit").read_text().strip() == "124"
    for _ in range(50):
        try:
            os.killpg(pid, 0)
        except ProcessLookupError:
            break
        time.sleep(0.1)
    with pytest.raises(ProcessLookupError):
        os.killpg(pid, 0)
    assert not (jobs_dir / f"{job_id}.state").exists()


def test_the_cap_never_fires_for_a_job_that_ended(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    jobs = JobManager(LocalEnvironment(), workspace=str(tmp_path), timeout_s=3)
    moved = jobs.run_foreground("sleep 1.5", timeout=1)
    job_id = moved["job_id"]
    jobs_dir = tmp_path / ".agents/jobs"
    time.sleep(4)
    assert (jobs_dir / f"{job_id}.exit").read_text().strip() == "0"
    assert not (jobs_dir / f"{job_id}.capped").exists()


def test_the_callers_internal_names_stay_out_of_the_shell_state(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    jobs = JobManager(LocalEnvironment(), workspace=str(tmp_path))
    out = jobs.run_foreground("declare -f; declare -px; alias", timeout=30)
    text = out["result"].stdout
    assert "__cw_" not in text and "__CW_" not in text
