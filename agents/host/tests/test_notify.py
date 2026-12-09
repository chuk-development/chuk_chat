"""The host's cloud notification (docs/WIRE_CONTRACT.md, P7): one row per run
with the user's own token, then the Edge Function; never the answer text;
one per run; refresh on 401; outbox when the cloud is away."""

from __future__ import annotations

import json
import sqlite3
import time

import httpx

from chuk_agents_runtime import StateStore, SupabaseSession

from chuk_agents_host.coworker_names import CoworkerNameStore, host_agent_id
from chuk_agents_host.desktop_notify import DesktopNotifier
from chuk_agents_host.desktop_notify import completion_text as desktop_completion_text
from chuk_agents_host.notify import SupabaseNotifier

SUPABASE = "https://proj.supabase.co"


class _Cloud:
    """A scripted Supabase: records every request, answers by path."""

    def __init__(self) -> None:
        self.requests: list[httpx.Request] = []
        self.reject_first_insert = False
        self.fail_insert = False
        self.duplicate_insert = False
        self._refreshed = False
        # The stored row a duplicate insert finds (``id``, ``pushed_at``).
        self.existing_rows: list[dict] = []
        self.function_answer = httpx.Response(200, json={"sent": 1, "failed": 0})

    def handler(self, request: httpx.Request) -> httpx.Response:
        self.requests.append(request)
        path = request.url.path
        if path.endswith("/auth/v1/token"):
            self._refreshed = True
            return httpx.Response(200, json={"access_token": "fresh", "refresh_token": "r2", "expires_in": 3600})
        if path.endswith("/rest/v1/cowork_run_notifications") and request.method == "GET":
            return httpx.Response(200, json=self.existing_rows)
        if path.endswith("/rest/v1/cowork_run_notifications"):
            if self.fail_insert:
                return httpx.Response(503, text="down")
            if self.reject_first_insert and request.headers.get("Authorization") == "Bearer stale":
                return httpx.Response(401, json={"message": "JWT expired"})
            if self.duplicate_insert:
                # Like PostgREST: ignore-duplicates only covers the unique
                # key named in on_conflict; any other target is a 409.
                if request.url.params.get("on_conflict") != "user_id,run_id":
                    return httpx.Response(409, json={"code": "23505"})
                return httpx.Response(201, json=[])
            return httpx.Response(201, json=[{"id": "n-1"}])
        if path.endswith("/functions/v1/notify-run"):
            return self.function_answer
        return httpx.Response(404)

    def bodies(self, suffix: str) -> list[dict]:
        out = []
        for r in self.requests:
            if r.url.path.endswith(suffix):
                data = json.loads(r.content.decode() or "null")
                out.extend(data if isinstance(data, list) else [data])
        return out


def _session(cloud: _Cloud, token: str = "good") -> SupabaseSession:
    client = httpx.Client(transport=httpx.MockTransport(cloud.handler))
    return SupabaseSession(
        access_token=token, refresh_token="r1", supabase_url=SUPABASE, anon_key="anon",
        http_client=client,
    )


def _notifier(tmp_path, cloud: _Cloud, session: SupabaseSession, *, desktop=None) -> SupabaseNotifier:
    return SupabaseNotifier(
        session_provider=lambda: session,
        user_id_provider=lambda: "user-1",
        agent_provider=lambda: ("agent-1", "Ada"),
        db_path=str(tmp_path / "state.db"),
        desktop=desktop,
        http_client=httpx.Client(transport=httpx.MockTransport(cloud.handler)),
        background=False,
        ntfy_topic="",
        webhook_url="",
    )


def _finished_run(tmp_path, run_id: str = "run-1") -> dict:
    store = StateStore(str(tmp_path / "state.db"))
    sid = store.route("thread-1")
    store.begin_run(run_id, sid, "thread-1", "count to 20 slowly")
    store.append_message(sid, "user", {"role": "user", "content": "count to 20 slowly"})
    store.finish_run(run_id, reason="finished", final_answer="the total is 210", iterations=3, tokens_spent=9)
    store.close()
    return {
        "run_id": run_id, "session_key": "thread-1", "prompt": "count to 20 slowly",
        "reason": "finished", "final_answer": "the total is 210", "error": None,
    }


def test_happy_path_inserts_a_row_then_calls_the_function_with_no_answer_text(tmp_path):
    cloud = _Cloud()
    session = _session(cloud)
    calls, runner = [], lambda argv: calls.append(list(argv))
    desktop = DesktopNotifier(runner=runner, enabled=True, system="Linux", which=lambda n: "/x", background=False)
    notifier = _notifier(tmp_path, cloud, session, desktop=desktop)

    assert notifier.notify_run_finished(_finished_run(tmp_path)) is True

    rows = cloud.bodies("/rest/v1/cowork_run_notifications")
    assert len(rows) == 1
    row = rows[0]
    assert row["user_id"] == "user-1" and row["run_id"] == "run-1"
    assert row["kind"] == "completed" and row["session_key"] == "thread-1"
    # The row carries the name the user chose (none here), never the roster codename.
    assert row["agent_name"] == ""
    # Privacy: the answer and the prompt never leave the host.
    serialized = json.dumps(rows)
    assert "210" not in serialized and "count to 20" not in serialized
    # The user's own token, not a service key.
    insert = next(r for r in cloud.requests if r.url.path.endswith("cowork_run_notifications"))
    assert insert.headers["Authorization"] == "Bearer good" and insert.headers["apikey"] == "anon"
    assert "ignore-duplicates" in insert.headers["Prefer"]
    # Then the function, with the row id.
    assert cloud.bodies("/functions/v1/notify-run") == [{"notification_id": "n-1"}]
    # And the desktop toast, once.
    assert len(calls) == 1 and calls[0][0] == "notify-send"
    assert notifier.delivered == 1


def test_one_notification_per_run(tmp_path):
    cloud = _Cloud()
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    summary = _finished_run(tmp_path)
    assert notifier.notify_run_finished(summary) is True
    assert notifier.notify_run_finished(summary) is False
    assert len(cloud.bodies("/rest/v1/cowork_run_notifications")) == 1
    assert notifier.dropped_duplicates == 1


def test_a_blocked_goal_is_announced_once_per_block(tmp_path):
    """``goal.needs_user`` stays true on every later run of the thread; only
    the run that blocked the goal says so, and only once per block."""
    import time as _time

    cloud = _Cloud()
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    t0 = _time.time()
    blocked = {"id": "g1", "revision": 3, "needs_user": True, "updated_at": t0 + 1.0}

    first = _finished_run(tmp_path, "run-b1")
    first.update(started_at=t0, goal=dict(blocked))
    notifier.notify_run_finished(first)

    # An overlapping run that ended after the block: no second "blocked".
    overlap = _finished_run(tmp_path, "run-b2")
    overlap.update(started_at=t0 + 0.5, goal=dict(blocked))
    notifier.notify_run_finished(overlap)

    # A later ordinary chat turn in the same thread: a plain answer push.
    later = _finished_run(tmp_path, "run-b3")
    later.update(started_at=t0 + 5.0, goal=dict(blocked))
    notifier.notify_run_finished(later)

    # The goal resumed and blocked again (new revision): announced again.
    again = _finished_run(tmp_path, "run-b4")
    again.update(started_at=t0 + 10.0, goal={**blocked, "revision": 5, "updated_at": t0 + 11.0})
    notifier.notify_run_finished(again)

    bodies = [r["body"] for r in cloud.bodies("/rest/v1/cowork_run_notifications")]
    assert len(bodies) == 4
    told = ["goal is blocked" in b for b in bodies]
    assert told == [True, False, False, True]


def test_a_stale_token_is_refreshed_once_and_retried(tmp_path):
    cloud = _Cloud()
    cloud.reject_first_insert = True
    session = _session(cloud, token="stale")
    notifier = _notifier(tmp_path, cloud, session)
    assert notifier.notify_run_finished(_finished_run(tmp_path)) is True
    inserts = [r for r in cloud.requests if r.url.path.endswith("cowork_run_notifications")]
    assert [r.headers["Authorization"] for r in inserts] == ["Bearer stale", "Bearer fresh"]
    assert session.access_token == "fresh"
    assert notifier.delivered == 1


def test_a_failed_delivery_goes_to_the_outbox_and_flushes_later(tmp_path):
    cloud = _Cloud()
    cloud.fail_insert = True
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    notifier.notify_run_finished(_finished_run(tmp_path))
    assert notifier.outbox_size == 1 and notifier.delivered == 0
    # The app re-provisions (fresh token) -> the outbox is retried.
    cloud.fail_insert = False
    notifier.flush_outbox()
    assert notifier.outbox_size == 0 and notifier.delivered == 1


def test_a_duplicate_row_skips_the_function(tmp_path):
    cloud = _Cloud()
    cloud.duplicate_insert = True
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    notifier.notify_run_finished(_finished_run(tmp_path))
    assert cloud.bodies("/functions/v1/notify-run") == []
    assert notifier.dropped_duplicates == 1
    assert notifier.outbox_size == 0


def test_a_duplicate_409_is_a_duplicate_not_a_failure(tmp_path):
    """An older PostgREST answer for the same duplicate: never park it."""
    def handler(request: httpx.Request) -> httpx.Response:
        if request.url.path.endswith("/rest/v1/cowork_run_notifications") and request.method == "POST":
            return httpx.Response(409, json={"code": "23505"})
        return cloud.handler(request)

    cloud = _Cloud()
    cloud.existing_rows = [{"id": "n-1", "pushed_at": "2026-12-07T10:00:00Z"}]
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    notifier._http = httpx.Client(transport=httpx.MockTransport(handler))
    notifier.notify_run_finished(_finished_run(tmp_path))
    assert notifier.dropped_duplicates == 1 and notifier.outbox_size == 0


def test_no_session_parks_the_record(tmp_path):
    cloud = _Cloud()
    notifier = SupabaseNotifier(
        session_provider=lambda: None,
        user_id_provider=lambda: "",
        agent_provider=lambda: ("a", "Ada"),
        db_path=str(tmp_path / "state.db"),
        http_client=httpx.Client(transport=httpx.MockTransport(cloud.handler)),
        background=False, ntfy_topic="", webhook_url="",
    )
    notifier.notify_run_finished(_finished_run(tmp_path))
    assert notifier.outbox_size == 1 and cloud.requests == []


def test_a_failed_run_notifies_as_failed(tmp_path):
    cloud = _Cloud()
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    summary = _finished_run(tmp_path, "run-2")
    summary["reason"], summary["error"] = "failed", "loop failed: Boom"
    notifier.notify_run_finished(summary)
    row = cloud.bodies("/rest/v1/cowork_run_notifications")[0]
    assert row["kind"] == "failed" and "Boom" not in json.dumps(row)


def _automation(tmp_path, automation_id: str, name: str) -> None:
    """The row the automation manager keeps in the same file as the runs."""
    conn = sqlite3.connect(str(tmp_path / "state.db"))
    conn.execute("CREATE TABLE IF NOT EXISTS automations (id TEXT PRIMARY KEY, name TEXT NOT NULL)")
    conn.execute("INSERT INTO automations (id, name) VALUES (?, ?)", (automation_id, name))
    conn.commit()
    conn.close()


def _named_coworker(tmp_path, name: str) -> None:
    store = CoworkerNameStore(str(tmp_path / "roster.db"))
    store.upsert(host_agent_id(), name, created_by_app=True)
    store.close()


def test_an_automation_run_names_the_automation_never_the_codename(tmp_path):
    cloud = _Cloud()
    _automation(tmp_path, "a1", "Wahlradar LT Sachsen-Anhalt 2026")
    _named_coworker(tmp_path, "Nova")
    notifier = SupabaseNotifier(
        session_provider=lambda: _session(cloud),
        user_id_provider=lambda: "user-1",
        # What the roster holds: a generated codename, also the workspace dir.
        agent_provider=lambda: ("agent-1", "ivory-lynx"),
        db_path=str(tmp_path / "state.db"),
        http_client=httpx.Client(transport=httpx.MockTransport(cloud.handler)),
        background=False, ntfy_topic="", webhook_url="",
    )
    summary = _finished_run(tmp_path)
    summary["origin"], summary["automation_id"] = "automation", "a1"
    try:
        assert notifier.notify_run_finished(summary) is True
    finally:
        # close() clears the process-wide agent-name provider; leaving it
        # installed would let this test name the agent in the next one.
        notifier.close()

    row = cloud.bodies("/rest/v1/cowork_run_notifications")[0]
    assert row["title"] == "Nova: Wahlradar LT Sachsen-Anhalt 2026"
    assert row["body"] == "The answer is ready. Open the app to read it."
    assert "ivory-lynx" not in json.dumps(row)


def test_a_run_with_no_names_stays_generic_rather_than_codenamed(tmp_path):
    cloud = _Cloud()
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    try:
        notifier.notify_run_finished(_finished_run(tmp_path))
    finally:
        notifier.close()
    row = cloud.bodies("/rest/v1/cowork_run_notifications")[0]
    assert row["title"] == "Your agent"
    assert "Ada" not in row["title"]


def test_the_desktop_path_of_the_host_speaks_the_same_language(tmp_path):
    """``host._announce_run`` composes its own text through
    ``desktop_notify.completion_text`` with only the roster name; the notifier
    installs the lookup so that path names the agent too."""
    cloud = _Cloud()
    _named_coworker(tmp_path, "Nova")
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    try:
        assert desktop_completion_text("ivory-lynx") == (
            "Nova", "The answer is ready. Open the app to read it.",
        )
    finally:
        notifier.close()
    # ``close`` clears the provider again: no global left behind.
    assert desktop_completion_text("ivory-lynx")[0] == "Your agent"


def test_an_approval_names_the_coworker(tmp_path):
    cloud = _Cloud()
    _named_coworker(tmp_path, "Nova")
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    try:
        notifier.notify_approval_pending({"request_id": "req-1"})
    finally:
        notifier.close()
    row = cloud.bodies("/rest/v1/cowork_run_notifications")[0]
    assert row["title"] == "Nova needs your approval" and row["kind"] == "approval_needed"


def test_a_takeover_gets_its_own_push_text(tmp_path):
    cloud = _Cloud()
    _named_coworker(tmp_path, "Nova")
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    try:
        notifier.notify_approval_pending(
            {
                "request_id": "req-2",
                "approval_id": "ap-2",
                "action": "browser_takeover",
                "kind": "login",
                "site": "github.com",
            }
        )
    finally:
        notifier.close()
    row = cloud.bodies("/rest/v1/cowork_run_notifications")[0]
    assert row["title"] == "Nova needs you in the browser"
    # The push is not end-to-end: never the site.
    assert row["body"] == "Sign in in the browser." and row["kind"] == "approval_needed"
    assert "github.com" not in row["title"] + row["body"]


def test_an_approval_push_follows_the_thread_it_names(tmp_path):
    cloud = _Cloud()
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    try:
        notifier.notify_approval_pending({"request_id": "req-3", "session_key": "agent:x"})
    finally:
        notifier.close()
    row = cloud.bodies("/rest/v1/cowork_run_notifications")[0]
    assert row["session_key"] == "agent:x"


def test_a_dead_connector_sign_in_sends_one_named_notice(tmp_path):
    """Bead chuk_chat-meoz: the grant store reports a dead sign-in once; the
    push names the connector and routes the tap to its Reconnect."""
    cloud = _Cloud()
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    info = {"grant": "g" * 64, "name": "Fastmail", "connector_id": "fastmail", "reason": "invalid_grant"}

    notifier.notify_connector_expired(info)

    rows = cloud.bodies("/rest/v1/cowork_run_notifications")
    assert len(rows) == 1
    row = rows[0]
    assert row["kind"] == "mcp_signin_expired"
    assert row["title"] == "Fastmail: sign-in expired"
    assert row["body"] == "Tap to sign in again."
    assert row["session_key"] == "mcp-connector:fastmail"
    # One row per dead grant: a retry carries the same run id.
    assert row["run_id"] == "mcp-auth:" + "g" * 32
    # No reason, no token, no URL in the push.
    assert "invalid_grant" not in json.dumps(row)


# -- answer preview, sealed per pairing, avatar icon (docs/agents/NOTIFICATIONS.md)


def _trust(channel_id: str, key: bytes):
    from types import SimpleNamespace

    return SimpleNamespace(channel_id=channel_id, channel_key=key)


def test_the_row_carries_the_preview_only_sealed_per_pairing(tmp_path):
    from chuk_agents_host.push_preview import open_preview

    cloud = _Cloud()
    key_a, key_b = bytes(range(32)), bytes(32)
    toasts: list[tuple] = []

    class _Desktop:
        def notify(self, title, body, *, icon=None):
            toasts.append((title, body, icon))
            return True

    notifier = SupabaseNotifier(
        session_provider=lambda: _session(cloud),
        user_id_provider=lambda: "user-1",
        agent_provider=lambda: ("agent-1", "ivory-lynx"),
        db_path=str(tmp_path / "state.db"),
        desktop=_Desktop(),
        http_client=httpx.Client(transport=httpx.MockTransport(cloud.handler)),
        background=False, ntfy_topic="", webhook_url="",
        trusts_provider=lambda: [_trust("ch-a", key_a), _trust("ch-b", key_b)],
        agent_id_for=lambda key: "local:" + key,
        avatar_for=lambda agent_id: f"/ws/avatars/{agent_id.replace(':', '_')}.png",
    )
    summary = _finished_run(tmp_path)
    summary["final_answer"] = "## Done\nThe **total** is 210."
    notifier.notify_run_finished(summary)

    row = cloud.bodies("/rest/v1/cowork_run_notifications")[0]
    # The readable columns stay generic.
    assert row["body"] == "The answer is ready. Open the app to read it."
    assert "total" not in row["title"] + row["body"]
    assert sorted(row["preview_sealed"]) == ["ch-a", "ch-b"]
    for channel_id, key in (("ch-a", key_a), ("ch-b", key_b)):
        opened = json.loads(open_preview(key, row["preview_sealed"][channel_id]))
        assert opened == {
            "v": 1, "title": row["title"], "body": "Done The total is 210.",
            "agent_id": "local:thread-1", "session_key": "thread-1", "run_id": "run-1",
        }
    # The local toast shows the preview with the agent's avatar.
    assert toasts == [(row["title"], "Done The total is 210.", "/ws/avatars/local_thread-1.png")]


def test_no_pairing_means_no_sealed_column(tmp_path):
    cloud = _Cloud()
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    notifier.notify_run_finished(_finished_run(tmp_path))
    assert "preview_sealed" not in cloud.bodies("/rest/v1/cowork_run_notifications")[0]


def test_keyless_sinks_get_the_generic_text_never_the_preview(tmp_path):
    cloud = _Cloud()
    sink_requests: list[httpx.Request] = []

    def handler(request: httpx.Request) -> httpx.Response:
        if request.url.host in ("ntfy.sh", "hook.example"):
            sink_requests.append(request)
            return httpx.Response(200)
        return cloud.handler(request)

    notifier = SupabaseNotifier(
        session_provider=lambda: _session(cloud),
        user_id_provider=lambda: "user-1",
        agent_provider=lambda: ("agent-1", "Ada"),
        db_path=str(tmp_path / "state.db"),
        http_client=httpx.Client(transport=httpx.MockTransport(handler)),
        background=False, ntfy_topic="topic", webhook_url="https://hook.example/x",
        trusts_provider=lambda: [_trust("ch-a", bytes(32))],
    )
    notifier.notify_run_finished(_finished_run(tmp_path))
    assert len(sink_requests) == 2
    for request in sink_requests:
        assert b"210" not in request.content
    assert sink_requests[0].content == b"The answer is ready. Open the app to read it."


def test_a_missing_preview_column_still_sends_the_push(tmp_path):
    """The host can run before the migration: PostgREST refuses the unknown
    column, the host sends the row again without it."""
    cloud = _Cloud()
    original = cloud.handler

    def handler(request: httpx.Request) -> httpx.Response:
        if request.url.path.endswith("/rest/v1/cowork_run_notifications") and b"preview_sealed" in request.content:
            cloud.requests.append(request)
            return httpx.Response(
                400, json={"code": "PGRST204", "message": "Could not find the 'preview_sealed' column"}
            )
        return original(request)

    notifier = SupabaseNotifier(
        session_provider=lambda: _session(cloud),
        user_id_provider=lambda: "user-1",
        agent_provider=lambda: ("agent-1", "Ada"),
        db_path=str(tmp_path / "state.db"),
        http_client=httpx.Client(transport=httpx.MockTransport(handler)),
        background=False, ntfy_topic="", webhook_url="",
        trusts_provider=lambda: [_trust("ch-a", bytes(32))],
    )
    notifier.notify_run_finished(_finished_run(tmp_path))
    assert notifier.delivered == 1
    rows = cloud.bodies("/rest/v1/cowork_run_notifications")
    assert "preview_sealed" in rows[0] and "preview_sealed" not in rows[1]


def test_the_desktop_only_path_shows_the_preview_once(tmp_path):
    cloud = _Cloud()
    calls, runner = [], lambda argv: calls.append(list(argv))
    desktop = DesktopNotifier(runner=runner, enabled=True, system="Linux", which=lambda n: "/x", background=False)
    notifier = SupabaseNotifier(
        session_provider=lambda: _session(cloud),
        user_id_provider=lambda: "user-1",
        agent_provider=lambda: ("agent-1", "Ada"),
        db_path=str(tmp_path / "state.db"),
        desktop=desktop,
        http_client=httpx.Client(transport=httpx.MockTransport(cloud.handler)),
        background=False, ntfy_topic="", webhook_url="",
        avatar_for=lambda agent_id: "/ws/avatars/a.png",
    )
    summary = _finished_run(tmp_path)
    assert notifier.notify_desktop_only(summary) is True
    assert notifier.notify_desktop_only(summary) is False
    assert len(calls) == 1
    assert calls[0][-1] == "the total is 210"
    assert "--icon=/ws/avatars/a.png" in calls[0]
    # No cloud row: the app is attached.
    assert cloud.requests == []


# -- delivery guarantees (docs/research/AGENT_UX_2026-12-02.md, F4, F5) -------


def test_a_row_that_exists_but_was_never_pushed_is_pushed_now(tmp_path):
    cloud = _Cloud()
    cloud.duplicate_insert = True
    cloud.existing_rows = [{"id": "n-old", "pushed_at": None}]
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    notifier.notify_run_finished(_finished_run(tmp_path))
    assert cloud.bodies("/functions/v1/notify-run") == [{"notification_id": "n-old"}]
    assert notifier.delivered == 1 and notifier.outbox_size == 0


def test_a_push_no_device_got_stays_parked(tmp_path):
    cloud = _Cloud()
    cloud.function_answer = httpx.Response(502, json={"sent": 0, "failed": 1, "retryable": True})
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    notifier.notify_run_finished(_finished_run(tmp_path))
    assert notifier.delivered == 0 and notifier.outbox_size == 1
    cloud.function_answer = httpx.Response(200, json={"sent": 0, "failed": 0, "no_devices": True})
    notifier.flush_outbox()
    assert notifier.outbox_size == 1
    cloud.duplicate_insert = True
    cloud.existing_rows = [{"id": "n-1", "pushed_at": None}]
    cloud.function_answer = httpx.Response(200, json={"sent": 1, "failed": 0})
    notifier.flush_outbox()
    assert notifier.delivered == 1 and notifier.outbox_size == 0


def test_a_parked_push_survives_a_restart_and_is_sent_without_the_app(tmp_path):
    cloud = _Cloud()
    cloud.fail_insert = True
    path = str(tmp_path / "push-outbox.db")
    first = SupabaseNotifier(
        session_provider=lambda: _session(cloud),
        user_id_provider=lambda: "user-1",
        agent_provider=lambda: ("agent-1", "Ada"),
        db_path=str(tmp_path / "state.db"),
        http_client=httpx.Client(transport=httpx.MockTransport(cloud.handler)),
        background=False, ntfy_topic="", webhook_url="", outbox_path=path,
    )
    first.notify_run_finished(_finished_run(tmp_path))
    assert first.outbox_size == 1
    first.close()
    cloud.fail_insert = False
    second = SupabaseNotifier(
        session_provider=lambda: _session(cloud),
        user_id_provider=lambda: "user-1",
        agent_provider=lambda: ("agent-1", "Ada"),
        db_path=str(tmp_path / "state.db"),
        http_client=httpx.Client(transport=httpx.MockTransport(cloud.handler)),
        background=False, ntfy_topic="", webhook_url="", outbox_path=path,
        retry_interval=0.05,
    )
    assert second.outbox_size == 1
    # Not due yet (backoff); a forced pass is what a re-provision does, the
    # retry thread does the same once the backoff passed.
    assert second.retry_due() == 0
    second.outbox._conn.execute("UPDATE outbox SET next_at=0")
    second.start()
    deadline = time.time() + 2.0
    while second.outbox_size and time.time() < deadline:
        time.sleep(0.02)
    second.close()
    assert second.outbox_size == 0 and second.delivered == 1


def test_an_approval_row_is_one_per_approval_not_per_run(tmp_path):
    cloud = _Cloud()
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    notifier.notify_approval_pending({"approval_id": "a1", "request_id": "stream-1"})
    notifier.notify_approval_pending({"approval_id": "a2", "request_id": "stream-1"})
    ids = [b["run_id"] for b in cloud.bodies("/rest/v1/cowork_run_notifications")]
    assert ids == ["approval:a1", "approval:a2"]


def test_an_expired_approval_and_a_key_request_never_name_the_key_in_the_row(tmp_path):
    cloud = _Cloud()
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    notifier.notify_approval_expired({"approval_id": "a1", "session_key": "thread-1"})
    notifier.notify_secret_request({"request_id": "s1", "names": ["OPENAI_API_KEY"]})
    rows = cloud.bodies("/rest/v1/cowork_run_notifications")
    assert [r["run_id"] for r in rows] == ["approval-expired:a1", "secret:s1"]
    assert all("OPENAI_API_KEY" not in json.dumps(r) for r in rows)


def test_a_task_the_restart_stopped_is_pushed_once(tmp_path):
    cloud = _Cloud()
    notifier = _notifier(tmp_path, cloud, _session(cloud))
    store = StateStore(str(tmp_path / "state.db"))
    sid = store.route("thread-1")
    store.begin_run("cut", sid, "thread-1", "work")
    store.sweep_orphan_runs()
    store.close()
    assert notifier.notify_task_stopped({"run_id": "cut", "session_key": "thread-1"}) is True
    assert notifier.notify_task_stopped({"run_id": "cut", "session_key": "thread-1"}) is False
    rows = cloud.bodies("/rest/v1/cowork_run_notifications")
    assert len(rows) == 1 and rows[0]["kind"] == "failed"
