"""Delivery guarantees (docs/research/AGENT_UX_2026-12-02.md, F1-F4, F9, F3).

* F1: only a ``run_ack`` that says the user SEES the answer stops the push.
* F2: an approval and a key request wait for a visible ack like a run, and an
  approval nobody answered is pushed as "skipped".
* F4/F9: parked pushes and armed clocks survive a host restart.
* F3: a run a restart cut off is resumed (young) or reported (old).
"""

from __future__ import annotations

import threading
import time

import chuk_agents_host.host as host_module
from chuk_agents_host.host import LocalHost, ORIGIN_RESUME, RESUME_PROMPT
from chuk_agents_host.push_outbox import PushOutbox, backoff_for
from chuk_agents_runtime import StateStore


class _Notifier:
    def __init__(self, outbox: PushOutbox | None = None) -> None:
        self.calls: list[tuple[str, dict]] = []
        self.fired = threading.Event()
        self.outbox = outbox if outbox is not None else PushOutbox()

    def _note(self, kind: str, data: dict) -> bool:
        self.calls.append((kind, data))
        self.fired.set()
        return True

    def notify_run_finished(self, summary: dict) -> bool:
        return self._note("run", summary)

    def notify_approval_pending(self, info: dict) -> None:
        self._note("approval", info)

    def notify_approval_expired(self, info: dict) -> None:
        self._note("approval_expired", info)

    def notify_secret_request(self, info: dict) -> None:
        self._note("secret", info)

    def notify_task_stopped(self, info: dict) -> bool:
        return self._note("stopped", info)


def _host(tmp_path, monkeypatch, *, attached=True, timeout=0.15, outbox=None):
    monkeypatch.setattr(host_module, "RUN_ACK_TIMEOUT_SECONDS", timeout)
    host = LocalHost(
        port=0,
        workspace_dir=str(tmp_path),
        agent_name="t",
        channel_id="testchannel00",
        digits="428913",
        model_factory_override=lambda: None,
    )
    notifier = _Notifier(outbox)
    host._notifier = notifier  # type: ignore[assignment]
    host._controller_attached = lambda: attached  # type: ignore[method-assign]
    return host, notifier


def _summary(run_id="run-1"):
    return {"run_id": run_id, "session_key": "thread-1", "reason": "finished", "origin": "app"}


# -- F1 ---------------------------------------------------------------------


def test_an_ack_from_a_device_that_does_not_show_the_answer_keeps_the_push(tmp_path, monkeypatch):
    host, notifier = _host(tmp_path, monkeypatch)
    host._on_run_finished(_summary())
    # The desktop app rendered the done in a window nobody looks at.
    host._on_run_ack({"run_id": "run-1", "visible": False, "device_id": "desktop"})
    # An old app's ack carries no ``visible``: it does not count either.
    host._on_run_ack({"run_id": "run-1"})
    assert notifier.fired.wait(2.0)
    assert [k for k, _ in notifier.calls] == ["run"]


def test_a_visible_ack_stops_the_push(tmp_path, monkeypatch):
    host, notifier = _host(tmp_path, monkeypatch)
    host._on_run_finished(_summary())
    host._on_run_ack({"run_id": "run-1", "visible": True, "device_id": "phone"})
    assert not notifier.fired.wait(0.4)
    assert notifier.outbox.waits() == []


# -- F2 ---------------------------------------------------------------------


def test_an_approval_with_an_app_attached_is_pushed_when_nobody_sees_the_card(tmp_path, monkeypatch):
    host, notifier = _host(tmp_path, monkeypatch)
    host._on_approval_pending({"approval_id": "ap-1", "request_id": "r", "session_key": "thread-1"})
    assert notifier.calls == []
    assert notifier.fired.wait(2.0)
    assert [k for k, _ in notifier.calls] == ["approval"]


def test_a_visible_card_ack_stops_the_approval_push(tmp_path, monkeypatch):
    host, notifier = _host(tmp_path, monkeypatch)
    host._on_approval_pending({"approval_id": "ap-1", "request_id": "r", "session_key": "thread-1"})
    host._on_run_ack({"approval_id": "ap-1", "visible": True, "device_id": "desktop"})
    assert not notifier.fired.wait(0.4)


def test_an_approval_with_no_app_is_pushed_at_once(tmp_path, monkeypatch):
    host, notifier = _host(tmp_path, monkeypatch, attached=False)
    host._on_approval_pending({"approval_id": "ap-1", "request_id": "r"})
    assert [k for k, _ in notifier.calls] == ["approval"]


def test_an_expired_approval_is_pushed_and_its_clock_dropped(tmp_path, monkeypatch):
    host, notifier = _host(tmp_path, monkeypatch, timeout=5.0)
    host._on_approval_pending({"approval_id": "ap-1", "request_id": "r"})
    host._on_approval_pending({"approval_id": "ap-1", "request_id": "r", "expired": True})
    assert [k for k, _ in notifier.calls] == ["approval_expired"]
    assert host._ack_pending == {}


def test_a_key_request_is_pushed_not_only_a_desktop_toast(tmp_path, monkeypatch):
    host, notifier = _host(tmp_path, monkeypatch, attached=False)
    host._on_secret_request_pending({"request_id": "s-1", "names": ["API_KEY"], "session_key": "t"})
    assert [k for k, _ in notifier.calls] == ["secret"]


def test_a_key_request_with_an_app_attached_waits_for_the_visible_ack(tmp_path, monkeypatch):
    host, notifier = _host(tmp_path, monkeypatch)
    host._on_secret_request_pending({"request_id": "s-1", "names": ["API_KEY"]})
    host._on_run_ack({"secret_request_id": "s-1", "visible": True})
    assert not notifier.fired.wait(0.4)


# -- F9 ---------------------------------------------------------------------


def test_a_clock_survives_a_host_stop_and_fires_at_the_next_start(tmp_path, monkeypatch):
    path = str(tmp_path / "push-outbox.db")
    host, notifier = _host(tmp_path, monkeypatch, timeout=5.0, outbox=PushOutbox(path))
    host._on_run_finished(_summary())
    host._cancel_ack_timers()  # the host stops
    assert notifier.calls == []
    # Next process: the row is there, overdue by now (pretend), so it fires.
    store = PushOutbox(path)
    rows = store.waits()
    assert [r[0] for r in rows] == ["run-1"]
    store.arm("run-1", "run", rows[0][2], time.time() - 1)
    host2, notifier2 = _host(tmp_path, monkeypatch, outbox=store)
    host2._restore_waits()
    assert notifier2.fired.wait(2.0)
    assert [d["run_id"] for _, d in notifier2.calls] == ["run-1"]
    assert store.waits() == []


def test_an_approval_clock_from_a_dead_host_is_dropped_not_pushed(tmp_path, monkeypatch):
    store = PushOutbox()
    store.arm("approval:ap-1", "approval", {"approval_id": "ap-1"}, time.time() - 1)
    host, notifier = _host(tmp_path, monkeypatch, outbox=store)
    host._restore_waits()
    assert not notifier.fired.wait(0.3)
    assert store.waits() == []


# -- F4 outbox ----------------------------------------------------------------


def test_the_outbox_is_durable_and_backs_off(tmp_path):
    now = [1000.0]
    path = str(tmp_path / "o.db")
    box = PushOutbox(path, clock=lambda: now[0])
    box.park("run-1", {"run_id": "run-1"})
    assert box.due() == []  # first retry after the first backoff step
    now[0] += backoff_for(1)
    assert [r["run_id"] for r in box.due()] == ["run-1"]
    box.park("run-1", {"run_id": "run-1"})
    assert box.attempts("run-1") == 2
    reopened = PushOutbox(path, clock=lambda: now[0])
    assert reopened.size() == 1
    assert [r["run_id"] for r in reopened.due(force=True)] == ["run-1"]
    reopened.done("run-1")
    assert reopened.size() == 0


def test_a_stale_push_is_dropped(tmp_path):
    now = [0.0]
    box = PushOutbox(clock=lambda: now[0])
    box.park("old", {"run_id": "old"})
    now[0] = 49 * 3600.0
    assert box.due() == [] and box.size() == 0


# -- F3 resume ----------------------------------------------------------------


class _Executor:
    def __init__(self) -> None:
        self.submitted: list[tuple[str, str, dict]] = []

    def submit_task(self, session_key, prompt, meta):
        self.submitted.append((session_key, prompt, meta))
        return f"resume-{len(self.submitted)}"


def _cut_off_runs(tmp_path, rows):
    store = StateStore(str(tmp_path / "executor-state.db"))
    try:
        for run_id, key, origin, age in rows:
            sid = store.route(key)
            store.begin_run(run_id, sid, key, "do it", origin=origin)
            store._conn().execute(
                "UPDATE runs SET started_at=? WHERE run_id=?", (time.time() - age, run_id)
            )
            store._conn().commit()
    finally:
        store.close()


def test_a_restart_resumes_a_young_run_and_reports_an_old_one(tmp_path, monkeypatch):
    host, notifier = _host(tmp_path, monkeypatch)
    _cut_off_runs(
        tmp_path,
        [
            ("young", "thread-a", "app", 60),
            ("young-2", "thread-a", "app", 30),  # same thread: one resume
            ("old", "thread-b", "app", 7200),
            ("goal", "thread-c", "goal", 10),  # owns its retry
            ("again", "thread-d", ORIGIN_RESUME, 10),  # never resumed twice
        ],
    )
    host._sweep_orphan_runs()
    executor = _Executor()
    host._mail_executor = lambda: executor  # type: ignore[method-assign]
    host._process_resumes()
    assert [(k, p, m["origin"]) for k, p, m in executor.submitted] == [
        ("thread-a", RESUME_PROMPT, ORIGIN_RESUME)
    ]
    assert [(k, d["run_id"]) for k, d in notifier.calls] == [("stopped", "old")]
    assert not (tmp_path / "pending-resumes.json").exists()


def test_a_resume_waits_for_the_executor_and_survives_a_second_restart(tmp_path, monkeypatch):
    host, notifier = _host(tmp_path, monkeypatch)
    _cut_off_runs(tmp_path, [("young", "thread-a", "app", 60)])
    host._sweep_orphan_runs()
    host._mail_executor = lambda: None  # type: ignore[method-assign]
    host._process_resumes()
    assert (tmp_path / "pending-resumes.json").exists()
    # The host restarts again before any app or task server came up.
    host2, _ = _host(tmp_path, monkeypatch)
    host2._sweep_orphan_runs()
    executor = _Executor()
    host2._mail_executor = lambda: executor  # type: ignore[method-assign]
    host2._process_resumes()
    assert [k for k, _, _ in executor.submitted] == ["thread-a"]


# -- F6: the task server without the app ---------------------------------------


def test_a_paired_cloud_host_builds_its_task_server_with_no_app():
    import test_lost_task_frame as ltf
    from chuk_agents_crypto import DeviceIdentity
    from chuk_agents_host.cloud_party import CloudHostParty
    from chuk_agents_host.pairing_store import HostTrust

    identity = DeviceIdentity.generate()
    built: list[tuple] = []

    def build(opener, sealer, token, host):
        built.append((sealer, token))
        return ltf.FakeTaskServer()

    trust = HostTrust(ltf.CHANNEL, ltf.CHANNEL_KEY, ltf.PHONE, DeviceIdentity.generate().public_key)
    party = CloudHostParty(
        trust_provider=lambda: trust,
        transport=object(),
        channel_id=ltf.CHANNEL,
        pairing_factory=lambda: None,
        device_id="host",
        device_identity=identity,
        key_version=1,
        build_task_server=build,
        logger=lambda _m: None,
    )
    party.host_identity = identity  # type: ignore[attr-defined]
    party._send = lambda _m: None  # type: ignore[method-assign]
    token = {"type": "account_authentication", "access_token": "a", "user_id": "u"}
    assert party.provision_at_boot(token) is True
    assert party.task_server is not None and len(built) == 1
    # A second call (or the app's own provision later) builds nothing new.
    assert party.provision_at_boot(token) is True
    assert len(built) == 1
    # The app connects later: its provision is a re-provision, and a task
    # from it runs on the server built at boot.
    app = ltf.Wire(party, identity)
    app.resume()
    app.provision()
    assert len(built) == 1
    app.send({"type": "task", "prompt": "hi", "session_key": "s", "task_id": "t1"})
    assert party.task_server.submitted


def test_an_unpaired_cloud_party_does_not_provision_at_boot():
    import test_lost_task_frame as ltf
    from chuk_agents_crypto import DeviceIdentity
    from chuk_agents_host.cloud_party import CloudHostParty

    party = CloudHostParty(
        trust_provider=lambda: None,
        transport=object(),
        channel_id=ltf.CHANNEL,
        pairing_factory=lambda: None,
        device_id="host",
        device_identity=DeviceIdentity.generate(),
        key_version=1,
        build_task_server=lambda *a: ltf.FakeTaskServer(),
        logger=lambda _m: None,
    )
    assert party.provision_at_boot({"access_token": "a"}) is False
    assert party.task_server is None
