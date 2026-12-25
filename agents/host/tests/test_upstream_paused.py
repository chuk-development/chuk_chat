"""The user hears about an AI-service pause once (incident 2026-12-25).

The OpenRouter account had no credit. Every run of every agent parked at once.
The user must get ONE plain notice ("paused, continues automatically", no raw
402) and ONE "running again" notice, not one per run, also across a host
restart. A Telegram chat whose run parks reads the sentence once.
"""

from __future__ import annotations

from types import SimpleNamespace

import httpx
import pytest

from chuk_agents_host.gateways.store import GatewayStore
from chuk_agents_host.gateways.telegram import PAUSED_MESSAGE, TelegramGateway
from chuk_agents_host.gateways.telegram_api import TelegramBotApi
from chuk_agents_host.notification_text import (
    UPSTREAM_PAUSED_BODY,
    UPSTREAM_RESUMED_BODY,
    upstream_text,
)
from chuk_agents_host.notify import KIND_UPSTREAM_PAUSED, KIND_UPSTREAM_RESUMED, SupabaseNotifier
from chuk_agents_host.upstream_incident import INCIDENT_EXPIRES_S, UpstreamIncident

from test_telegram_gateway import OWNER, TOKEN, Clock, FakeBot, FakeHost, msg, pair


class _Now:
    def __init__(self) -> None:
        self.t = 1_000_000.0

    def __call__(self) -> float:
        return self.t


def _incident(tmp_path, now=None):
    sent: list[tuple[str, dict]] = []
    incident = UpstreamIncident(
        tmp_path / "upstream-incident.json",
        on_paused=lambda info: sent.append(("paused", info)),
        on_resumed=lambda info: sent.append(("resumed", info)),
        clock=now or _Now(),
    )
    return incident, sent


def _paused(run: str, session: str = "thread-1") -> dict:
    return {"state": "paused", "run_id": run, "session_key": session, "reason": "upstream_paused"}


def _resumed(run: str, session: str = "thread-1") -> dict:
    return {"state": "resumed", "run_id": run, "session_key": session}


# -- the wording ------------------------------------------------------------------


def test_the_wording_is_one_plain_sentence_without_a_status_code():
    title, body = upstream_text(resumed=False)
    assert body == (
        "The AI service is paused (credits). Your agents continue automatically when it is back."
    )
    assert title and "402" not in title + body and "HTTP" not in body
    title, body = upstream_text(resumed=True)
    assert "running again" in title.lower() and body == UPSTREAM_RESUMED_BODY


# -- one notice per incident ---------------------------------------------------------


def test_many_parked_runs_make_one_notice_and_one_running_again(tmp_path):
    incident, sent = _incident(tmp_path)
    assert incident.note(_paused("r1")) == "paused"
    for run in ("r2", "r3", "r4"):
        assert incident.note(_paused(run, session=f"agent-{run}")) is None
    assert incident.is_open
    assert incident.note(_resumed("r2")) == "resumed"
    # The other parked runs answer too: no second "running again".
    for run in ("r1", "r3", "r4"):
        assert incident.note(_resumed(run)) is None
    assert [kind for kind, _ in sent] == ["paused", "resumed"]
    # The notice opens the thread of the run that parked first.
    assert sent[0][1]["session_key"] == "thread-1"
    assert sent[0][1]["id"] == sent[1][1]["id"]
    assert not incident.is_open


def test_a_resume_without_a_pause_is_quiet(tmp_path):
    incident, sent = _incident(tmp_path)
    assert incident.note(_resumed("r1")) is None
    assert incident.note({"state": "odd"}) is None
    assert sent == []


def test_a_restart_during_the_pause_neither_repeats_nor_loses_a_notice(tmp_path):
    now = _Now()
    first, sent_before = _incident(tmp_path, now)
    first.note(_paused("r1"))
    # The host restarts; the resumed run parks again.
    second, sent_after = _incident(tmp_path, now)
    now.t += 600
    assert second.note(_paused("r1-resume")) is None
    assert second.note(_resumed("r1-resume")) == "resumed"
    assert [k for k, _ in sent_before] == ["paused"]
    assert [k for k, _ in sent_after] == ["resumed"]


def test_a_new_pause_after_the_service_was_back_is_a_new_incident(tmp_path):
    now = _Now()
    incident, sent = _incident(tmp_path, now)
    incident.note(_paused("r1"))
    incident.note(_resumed("r1"))
    now.t += 3600
    assert incident.note(_paused("r9")) == "paused"
    assert [k for k, _ in sent] == ["paused", "resumed", "paused"]
    assert sent[0][1]["id"] != sent[2][1]["id"]


def test_an_incident_where_every_run_gave_up_expires(tmp_path):
    now = _Now()
    incident, sent = _incident(tmp_path, now)
    incident.note(_paused("r1"))
    now.t += INCIDENT_EXPIRES_S + 1
    assert not incident.is_open
    assert incident.note(_paused("r2")) == "paused"
    assert [k for k, _ in sent] == ["paused", "paused"]


def test_a_raising_sender_never_breaks_the_host(tmp_path):
    def boom(info):
        raise RuntimeError("push down")

    incident = UpstreamIncident(tmp_path / "x.json", on_paused=boom, on_resumed=boom)
    assert incident.note(_paused("r1")) == "paused"
    assert incident.note(_resumed("r1")) == "resumed"


# -- the push -------------------------------------------------------------------------


def test_the_push_names_the_incident_and_carries_the_plain_text(tmp_path):
    shown: list[tuple[str, str]] = []
    desktop = SimpleNamespace(notify=lambda title, body, **kw: shown.append((title, body)) or True)
    notifier = SupabaseNotifier(
        session_provider=lambda: None,
        user_id_provider=lambda: "u",
        agent_provider=lambda: ("agent", "Agent"),
        db_path=str(tmp_path / "state.db"),
        desktop=desktop,
        background=False,
        outbox_path=str(tmp_path / "outbox.db"),
    )
    records: list[dict] = []
    notifier._deliver_cloud = lambda record, retry_on_fail: records.append(record) or True  # type: ignore[method-assign]
    notifier.notify_upstream({"id": "123", "session_key": "thread-1"}, resumed=False)
    notifier.notify_upstream({"id": "123", "session_key": "thread-1"}, resumed=True)
    assert [r["kind"] for r in records] == [KIND_UPSTREAM_PAUSED, KIND_UPSTREAM_RESUMED]
    assert [r["run_id"] for r in records] == ["upstream:123:paused", "upstream:123:resumed"]
    assert records[0]["body"] == UPSTREAM_PAUSED_BODY
    assert records[0]["session_key"] == "thread-1"
    assert shown[0][1] == UPSTREAM_PAUSED_BODY
    assert all("402" not in r["title"] + r["body"] for r in records)
    notifier.close()


# -- the restart resume ------------------------------------------------------------


def test_a_parked_run_cut_off_by_a_restart_is_resumed_for_the_pause_window(tmp_path, monkeypatch):
    """A run parked 5 h ago is still resumed after a restart (the normal rule
    is one hour from its start); one parked 25 h ago is reported stopped."""
    import time as time_mod

    from chuk_agents_host import host as host_mod

    now = time_mod.time()
    fake = SimpleNamespace(
        _workspace=tmp_path,
        _log=lambda line: None,
        _pending_resumes=[],
    )
    for name in ("_queue_resumes", "_load_pending_resumes", "_save_pending_resumes", "_process_resumes"):
        setattr(fake, name, getattr(host_mod.LocalHost, name).__get__(fake))
    submitted: list[tuple] = []
    stopped: list[dict] = []
    fake._mail_executor = lambda: SimpleNamespace(
        submit_task=lambda key, prompt, meta: submitted.append((key, meta)) or "new-run"
    )
    fake._report_stopped = stopped.append
    fake._queue_resumes(
        [
            {"run_id": "parked-5h", "session_key": "a", "origin": "automation",
             "started_at": now - 6 * 3600, "parked_at": now - 5 * 3600},
            {"run_id": "parked-25h", "session_key": "b", "origin": "app",
             "started_at": now - 26 * 3600, "parked_at": now - 25 * 3600},
            {"run_id": "plain-2h", "session_key": "c", "origin": "app", "started_at": now - 2 * 3600},
        ]
    )
    fake._process_resumes()
    assert [key for key, _ in submitted] == ["a"]
    assert submitted[0][1]["resumes"] == "parked-5h"
    assert sorted(e["run_id"] for e in stopped) == ["parked-25h", "plain-2h"]


# -- Telegram ---------------------------------------------------------------------------


@pytest.fixture()
def tg(tmp_path):
    bot = FakeBot()
    api = TelegramBotApi(TOKEN, client=httpx.Client(transport=httpx.MockTransport(bot.handler)))
    ws = tmp_path / "ws"
    ws.mkdir()
    host = FakeHost(ws)
    store = GatewayStore(tmp_path / "state", "telegram")
    gw = TelegramGateway(api, host, store, clock=Clock(), log=lambda line: None)
    return SimpleNamespace(bot=bot, host=host, store=store, gw=gw)


def _beat(run_id: str, paused: bool) -> dict:
    retry = {"attempt": 1, "in": 60.0, "reason": "upstream_paused" if paused else "HTTP 503", "gives_up_in": 86000.0}
    if paused:
        retry.update(paused=True, retry_at="2026-12-25T10:00:00Z")
    return {"type": "heartbeat", "run_id": run_id, "phase": "retrying", "retry": retry}


def test_a_telegram_chat_reads_the_pause_once_then_the_answer(tg):
    pair(tg)
    tg.gw.handle_update(msg(OWNER, "hi"))
    for _ in range(3):
        tg.host.emit(_beat("run1", paused=True))
    tg.host.emit(_beat("run1", paused=False))
    tg.gw.pump()
    texts = tg.bot.texts()
    assert texts.count(PAUSED_MESSAGE) == 1
    assert all("402" not in t for t in texts)
    tg.host.emit({"type": "done", "run_id": "run1", "final_answer": "Here it is."})
    tg.gw.pump()
    assert tg.bot.texts()[-1] == "Here it is."


def test_a_plain_retry_beat_says_nothing_in_telegram(tg):
    pair(tg)
    tg.gw.handle_update(msg(OWNER, "hi"))
    before = len(tg.bot.texts())
    tg.host.emit(_beat("run1", paused=False))
    tg.gw.pump()
    assert PAUSED_MESSAGE not in tg.bot.texts()[before:]
