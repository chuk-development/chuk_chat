"""Completion notifications from the host (docs/WIRE_CONTRACT.md, P7).

When a run ends and no app is attached, the user must be told another way.
This module is the host's outbound side of that:

1. the desktop channel (:class:`DesktopNotifier`) — same machine, no cloud;
2. the cloud channel — one row in ``cowork_run_notifications`` (owner-only RLS,
   written with the user's own token), then a call to the Edge Function
   ``notify-run`` which pushes to the user's registered devices (FCM).

Rules:

- The readable row carries NO answer content. Its title names the agent, its
  body is generic. The answer preview (docs/agents/NOTIFICATIONS.md) goes
  only sealed, in ``preview_sealed``: one value per stored pairing, under a
  key from that pairing's channel key (:mod:`chuk_agents_host.push_preview`).
  The local desktop toast shows the preview as plain text, with the agent's
  avatar as its icon. The names are the ones the user knows — the agent they
  named, the automation they set up — never the roster's generated codename.
  :mod:`chuk_agents_host.notification_text` owns that wording and its lookup.
- One notification per run. ``runs.notified_at`` is set first, once; a second
  caller sees ``False`` and stops. The table's unique key and the function's
  ``pushed_at`` check make a retry harmless.
- Never on the task worker. Delivery runs on one background thread, so a slow
  network can never delay the next task.
- Durable outbox (:mod:`chuk_agents_host.push_outbox`). A failed delivery
  is kept in SQLite, so it survives a host restart, and a retry thread sends
  it again with backoff (30 s, 2 min, 10 min, ...) with or without an app.
  A re-provision retries every parked push at once. A push counts as sent
  only when ``notify-run`` says at least one device got it: a row that
  exists with an empty ``pushed_at`` (a half-failed earlier try) is sent
  again, not skipped.
- Optional keyless sinks (``AGENTS_NTFY_TOPIC``, ``AGENTS_WEBHOOK_URL``) for
  self-hosters without Firebase. They have no key, so they get the generic
  text only.
"""

from __future__ import annotations

import json
import os
import threading
from collections.abc import Callable, Iterable
from concurrent.futures import ThreadPoolExecutor
from typing import Any

import httpx

from chuk_agents_runtime import StateStore, SupabaseSession

from .desktop_notify import DesktopNotifier, set_labels_provider
from .notification_text import (
    RunLabels,
    approval_expired_text,
    approval_text,
    budget_text,
    completion_text,
    connector_expired_text,
    resolve_labels,
    restart_text,
    secret_request_text,
    takeover_text,
    upstream_text,
)
from .push_outbox import PushOutbox, outbox_key
from .push_preview import preview_plaintext, seal_for_trusts

KIND_COMPLETED = "completed"
KIND_FAILED = "failed"
KIND_APPROVAL = "approval_needed"
KIND_BUDGET = "budget"
#: A connector's sign-in died. The app opens that connector's Reconnect.
KIND_MCP_SIGNIN_EXPIRED = "mcp_signin_expired"
#: Incident 2026-12-25: the AI service is paused / back (one each per incident).
KIND_UPSTREAM_PAUSED = "upstream_paused"
KIND_UPSTREAM_RESUMED = "upstream_resumed"
#: The ``session_key`` prefix of that notification: the app reads the
#: connector id after it (lib/core/notifications/notification_router.dart).
MCP_CONNECTOR_TARGET = "mcp-connector:"

#: What ``notify-run`` made of one push (:meth:`SupabaseNotifier._call_function`).
PUSH_SENT = "sent"
PUSH_NO_DEVICES = "no_devices"
PUSH_ALL_FAILED = "all_failed"

#: A pending cloud delivery: the row to insert, as the REST API wants it.
Record = dict[str, Any]


class SupabaseNotifier:
    """Host → Supabase → push. See the module docstring."""

    TABLE = "cowork_run_notifications"
    FUNCTION = "notify-run"

    def __init__(
        self,
        *,
        session_provider: Callable[[], SupabaseSession | None],
        user_id_provider: Callable[[], str],
        agent_provider: Callable[[], tuple[str, str]],
        db_path: str,
        roster_path: str | None = None,
        desktop: DesktopNotifier | None = None,
        http_client: httpx.Client | None = None,
        logger: Callable[[str], None] | None = None,
        ntfy_topic: str | None = None,
        webhook_url: str | None = None,
        max_outbox: int = 50,
        background: bool = True,
        timeout: float = 8.0,
        trusts_provider: Callable[[], Iterable[Any]] | None = None,
        agent_id_for: Callable[[str], str] | None = None,
        avatar_for: Callable[[str], str | None] | None = None,
        outbox_path: str | None = None,
        retry_interval: float = 15.0,
    ) -> None:
        self._session_provider = session_provider
        self._user_id_provider = user_id_provider
        self._agent_provider = agent_provider
        self._db_path = db_path
        # The agent's name lives in ``roster.db``, next to the state file.
        self._roster_path = roster_path
        self._desktop = desktop
        self._http = http_client
        self._log = logger or (lambda _m: None)
        self._ntfy_topic = ntfy_topic if ntfy_topic is not None else os.environ.get("AGENTS_NTFY_TOPIC")
        self._webhook_url = webhook_url if webhook_url is not None else os.environ.get("AGENTS_WEBHOOK_URL")
        self._timeout = timeout
        # The stored pairings (``HostTrust``): one sealed preview per record.
        self._trusts_provider = trusts_provider or (lambda: ())
        # The app's agent id for a thread (a run's agent id is its session
        # key; the host's own thread maps to ``host:<device id>``).
        self._agent_id_for = agent_id_for or (lambda key: key)
        # The agent's avatar file, the icon of the desktop toast.
        self._avatar_for = avatar_for or (lambda _agent_id: None)
        # Parked pushes, durable when ``outbox_path`` is a file (the host
        # passes ``push-outbox.db`` in its state home). ``max_outbox`` is
        # kept for old callers; the store has its own bound.
        del max_outbox
        self._outbox = PushOutbox(outbox_path or ":memory:")
        self._retry_interval = retry_interval
        self._retry_stop = threading.Event()
        self._retry_thread: threading.Thread | None = None
        self._pool = ThreadPoolExecutor(max_workers=1, thread_name_prefix="agents-notify") if background else None
        # Diagnostics, read by tests and logs.
        self.delivered = 0
        self.dropped_duplicates = 0
        # The block transitions already announced: (session, goal id, revision).
        self._goal_blocks_told: set[tuple[str, str, int]] = set()
        self._goal_blocks_lock = threading.Lock()
        # The host's own desktop-only path composes its text through
        # ``desktop_notify.completion_text``, which has no store to read; hand
        # it this notifier's lookup so it names the agent, not the codename.
        set_labels_provider(self.labels)

    # -- entry points (called from the executor's hooks, via the host) -------

    def labels(self, summary: dict | None = None, *, session_key: str | None = None) -> RunLabels:
        """The names this notification should carry: the agent whose thread
        the run belongs to and, for a fired automation, the automation's own
        name. Never the roster codename."""
        fields = summary if isinstance(summary, dict) else {}
        automation_id = fields.get("automation_id")
        return resolve_labels(
            db_path=self._db_path,
            roster_path=self._roster_path,
            automation_id=str(automation_id) if automation_id else None,
            session_key=str(fields.get("session_key") or session_key or "") or None,
        )

    def _agent_id(self) -> str:
        """The row's identity column. Its sibling ``agent_name`` carries the
        name the user chose, not the roster name that comes with the id: the
        row is what the push renders, and a codename in a push is noise."""
        agent_id, _codename = self._agent_provider()
        return agent_id

    def notify_run_finished(self, summary: dict) -> bool:
        """Tell the user a run ended. Returns True when this call owns the
        notification (first for the run), False when it was already sent."""
        run_id = str(summary.get("run_id") or "")
        if run_id and not self._mark_notified_once(run_id):
            self.dropped_duplicates += 1
            return False
        failed = bool(summary.get("error")) or str(summary.get("reason") or "") == "failed"
        labels = self.labels(summary)
        goal_blocked = self._goal_blocked_now(summary)
        session_key = str(summary.get("session_key") or "default")
        title, body = completion_text(
            labels, failed=failed, goal_blocked=goal_blocked, answer=summary.get("final_answer"),
        )
        # The readable row stays generic; only the seal carries the preview.
        _, row_body = completion_text(labels, failed=failed, goal_blocked=goal_blocked)
        record = self._record(
            run_id=run_id,
            agent_id=self._agent_id(),
            agent_name=labels.coworker or "",
            session_key=session_key,
            kind=KIND_FAILED if failed else KIND_COMPLETED,
            title=title,
            body=row_body,
            preview_body=body,
        )
        self._fire(title, body, record)
        return True

    def notify_desktop_only(self, summary: dict) -> bool:
        """The toast alone, once per run: a fired automation that ended while
        an app was attached (the app shows the run; the push is not needed).
        Same text and icon as :meth:`notify_run_finished`."""
        if self._desktop is None:
            return False
        run_id = str(summary.get("run_id") or "")
        if run_id and not self._mark_notified_once(run_id):
            self.dropped_duplicates += 1
            return False
        failed = bool(summary.get("error")) or str(summary.get("reason") or "") == "failed"
        title, body = completion_text(
            self.labels(summary), failed=failed, answer=summary.get("final_answer"),
        )
        session_key = str(summary.get("session_key") or "default")
        self._show_desktop(title, body, self._icon_for(session_key))
        return True

    def _goal_blocked_now(self, summary: dict) -> bool:
        """The run's push says "the goal is blocked" only for the run in
        which the goal BECAME blocked, once per block. ``goal.needs_user``
        stays true on every later run of the thread until the user acts, and
        those runs are ordinary answers.

        The block belongs to this run when it was written after the run
        started (a ``blocked`` tool call in the run, or the round limit set at
        its end). The (goal id, revision) set stops a second run that
        overlapped the block from announcing it again."""
        goal = summary.get("goal")
        if not isinstance(goal, dict) or goal.get("needs_user") is not True:
            return False
        try:
            updated_at = float(goal.get("updated_at") or 0.0)
            started_at = float(summary.get("started_at") or 0.0)
        except (TypeError, ValueError):
            return False
        if started_at and updated_at < started_at:
            return False  # blocked before this run began: already told
        try:
            revision = int(goal.get("revision") or 0)
        except (TypeError, ValueError):
            revision = 0
        key = (str(summary.get("session_key") or "default"), str(goal.get("id") or ""), revision)
        with self._goal_blocks_lock:
            if key in self._goal_blocks_told:
                return False
            if len(self._goal_blocks_told) > 1000:
                self._goal_blocks_told.clear()
            self._goal_blocks_told.add(key)
        return True

    def notify_approval_pending(self, info: dict, *, session_key: str = "default") -> None:
        """A run is blocked on an approval nobody can see: a here.now publish,
        a per-action approval (``action_class``), or a browser takeover (``action: browser_takeover``, a login, a 2FA
        code or a CAPTCHA the user must do in the live view)."""
        session_key = str(info.get("session_key") or session_key)
        labels = self.labels(session_key=session_key)
        if info.get("action") == "browser_takeover":
            # Never the site: a push is not end-to-end (the sealed
            # approval_request carries it).
            title, body = takeover_text(labels, kind=str(info.get("kind") or ""))
        else:
            title, body = approval_text(labels, action_class=str(info.get("action_class") or ""))
        # One row per approval, not per run: two approvals of one run share
        # the stream's ``request_id``, and the table keeps one row per id.
        approval_id = str(info.get("approval_id") or "")
        record = self._record(
            run_id=(
                f"approval:{approval_id}"
                if approval_id
                else str(info.get("request_id") or "")
            ),
            agent_id=self._agent_id(),
            agent_name=labels.coworker or "",
            session_key=session_key,
            kind=KIND_APPROVAL,
            title=title,
            body=body,
        )
        self._fire(title, body, record)

    def notify_approval_expired(self, info: dict) -> None:
        """Nobody answered an approval in time and the step was denied
        (F2). One push per approval."""
        session_key = str(info.get("session_key") or "default")
        labels = self.labels(session_key=session_key)
        title, body = approval_expired_text(labels)
        approval_id = str(info.get("approval_id") or info.get("request_id") or "")
        record = self._record(
            run_id=f"approval-expired:{approval_id}",
            agent_id=self._agent_id(),
            agent_name=labels.coworker or "",
            session_key=session_key,
            kind=KIND_APPROVAL,
            title=title,
            body=body,
        )
        self._fire(title, body, record)

    def notify_secret_request(self, info: dict) -> None:
        """A run waits for an API key the user must type in the app. The
        readable row has no key names; the sealed preview and the local
        toast name them (names only, never a value)."""
        session_key = str(info.get("session_key") or "default")
        labels = self.labels(session_key=session_key)
        title, body = secret_request_text(labels)
        names = info.get("names")
        listed = ", ".join(str(n) for n in names) if isinstance(names, list) else ""
        preview = f"Open the app to enter: {listed}" if listed else body
        record = self._record(
            run_id=f"secret:{info.get('request_id') or ''}",
            agent_id=self._agent_id(),
            agent_name=labels.coworker or "",
            session_key=session_key,
            kind=KIND_APPROVAL,
            title=title,
            body=body,
            preview_body=preview,
        )
        self._fire(title, preview, record)

    def notify_task_stopped(self, info: dict) -> bool:
        """A task the host restart cut off and could not resume (F3). Once
        per run (``notified_at``), like a finished run."""
        run_id = str(info.get("run_id") or "")
        if run_id and not self._mark_notified_once(run_id):
            self.dropped_duplicates += 1
            return False
        session_key = str(info.get("session_key") or "default")
        labels = self.labels(info)
        title, body = restart_text(labels, resumed=False)
        record = self._record(
            run_id=run_id,
            agent_id=self._agent_id(),
            agent_name=labels.coworker or "",
            session_key=session_key,
            kind=KIND_FAILED,
            title=title,
            body=body,
        )
        self._fire(title, body, record)
        return True

    def notify_budget(self, info: dict) -> None:
        """An agent's week reached 80 % or 100 % of its budget
        (docs/WIRE_CONTRACT.md, "Cost per run and weekly budget"). The caller
        sends it once per level and week; the row's ``run_id`` names that
        (``budget:<session>:<week>:<level>``), so the table's one-row-per-run
        rule holds."""
        session_key = str(info.get("session_key") or "default")
        level = str(info.get("level") or "warning")
        labels = self.labels(session_key=session_key)
        title, body = budget_text(labels, level=level)
        week = int(float(info.get("week_starts_at") or 0))
        record = self._record(
            run_id=f"budget:{session_key}:{week}:{level}",
            agent_id=self._agent_id(),
            agent_name=labels.coworker or "",
            session_key=session_key,
            kind=KIND_BUDGET,
            title=title,
            body=body,
        )
        self._fire(title, body, record)

    def notify_upstream(self, info: dict, *, resumed: bool) -> None:
        """The AI service is paused (``resumed=False``) or back. The caller
        (:class:`~chuk_agents_host.upstream_incident.UpstreamIncident`) sends
        each once per incident; the row's ``run_id`` names the incident and
        the step, so the table's one-row-per-run rule drops a repeat. A tap
        opens the thread of the run that parked first."""
        session_key = str(info.get("session_key") or "default")
        incident = str(info.get("id") or "0")[:24]
        title, body = upstream_text(resumed=resumed)
        record = self._record(
            run_id=f"upstream:{incident}:{'resumed' if resumed else 'paused'}",
            agent_id=self._agent_id(),
            agent_name="",
            session_key=session_key,
            kind=KIND_UPSTREAM_RESUMED if resumed else KIND_UPSTREAM_PAUSED,
            title=title,
            body=body,
        )
        self._fire(title, body, record)

    def notify_connector_expired(self, info: dict) -> None:
        """A connector's sign-in can no longer be renewed (the provider said
        ``invalid_grant``). Once per dead grant: the row's ``run_id`` names the
        grant, so the table's one-row-per-run rule drops a repeat, and the
        grant store fires this only on the transition to dead."""
        name = str(info.get("name") or "")
        connector = str(info.get("connector_id") or name)
        title, body = connector_expired_text(name)
        record = self._record(
            run_id=f"mcp-auth:{str(info.get('grant') or connector)[:32]}",
            agent_id=self._agent_id(),
            agent_name="",
            session_key=f"{MCP_CONNECTOR_TARGET}{connector}",
            kind=KIND_MCP_SIGNIN_EXPIRED,
            title=title,
            body=body,
        )
        self._fire(title, body, record)

    def flush_outbox(self) -> None:
        """Retry every parked push now. Called when the app re-provisions (a
        fresh token) and on demand."""
        self._retry(force=True)

    def retry_due(self) -> int:
        """Retry the parked pushes whose backoff has passed. Returns how many
        were tried. The retry thread calls this; tests call it directly."""
        return self._retry(force=False)

    def _retry(self, *, force: bool) -> int:
        pending = self._outbox.due(force=force)
        if not pending:
            return 0
        self._submit(lambda: [self._deliver_cloud(r, retry_on_fail=True) for r in pending])
        return len(pending)

    def start(self) -> None:
        """Start the retry thread: a push parked by this or an earlier host
        process goes out when its backoff passes, whether or not an app ever
        connects. The first pass runs at once (pushes from before a restart)."""
        if self._retry_thread is not None:
            return

        def loop() -> None:
            while not self._retry_stop.is_set():
                try:
                    self.retry_due()
                except Exception as exc:  # noqa: BLE001 — the loop must live
                    self._log(f"notify: retry pass failed: {type(exc).__name__}")
                self._retry_stop.wait(self._retry_interval)

        self._retry_thread = threading.Thread(target=loop, name="agents-notify-retry", daemon=True)
        self._retry_thread.start()

    @property
    def outbox_size(self) -> int:
        return self._outbox.size()

    @property
    def outbox(self) -> PushOutbox:
        """The durable store; the host keeps its ack clocks in it too."""
        return self._outbox

    def close(self) -> None:
        set_labels_provider(None)
        self._retry_stop.set()
        if self._pool is not None:
            self._pool.shutdown(wait=False)

    # -- internals -------------------------------------------------------------

    def _mark_notified_once(self, run_id: str) -> bool:
        try:
            store = StateStore(self._db_path)
            try:
                return store.mark_run_notified(run_id)
            finally:
                store.close()
        except Exception:  # noqa: BLE001 — no store, no dedup; still notify once here
            return True

    def _record(self, *, preview_body: str | None = None, **fields: Any) -> Record:
        # Only these columns. No prompt, no answer, no tool output in the
        # clear — ever. The preview is in ``preview_sealed`` only.
        record: Record = {
            "run_id": fields["run_id"],
            "agent_id": fields["agent_id"],
            "agent_name": fields["agent_name"],
            "session_key": fields["session_key"],
            "kind": fields["kind"],
            "title": fields["title"],
            "body": fields["body"],
        }
        sealed = self._seal(
            title=fields["title"],
            body=preview_body if preview_body is not None else fields["body"],
            session_key=fields["session_key"],
            run_id=fields["run_id"],
        )
        if sealed:
            record["preview_sealed"] = sealed
        return record

    def _seal(self, *, title: str, body: str, session_key: str, run_id: str) -> dict[str, str]:
        """``{channel_id: sealed}`` for every stored pairing. Empty when there
        is none or sealing fails: the row then has the generic text only."""
        try:
            trusts = [t for t in (self._trusts_provider() or ()) if t is not None]
            if not trusts:
                return {}
            plaintext = preview_plaintext(
                title=title,
                body=body,
                agent_id=self._safe_agent_id(session_key),
                session_key=session_key,
                run_id=run_id,
            )
            return seal_for_trusts(trusts, plaintext)
        except Exception as exc:  # noqa: BLE001 — a seal must never lose the push
            self._log(f"notify: preview not sealed: {type(exc).__name__}")
            return {}

    def _safe_agent_id(self, session_key: str) -> str:
        try:
            return str(self._agent_id_for(session_key) or session_key)
        except Exception:  # noqa: BLE001
            return session_key

    def _icon_for(self, session_key: str) -> str | None:
        try:
            return self._avatar_for(self._safe_agent_id(session_key))
        except Exception:  # noqa: BLE001 — no avatar means the app logo
            return None

    def _show_desktop(self, title: str, body: str, icon: str | None) -> None:
        if self._desktop is None:
            return
        if icon:
            self._desktop.notify(title, body, icon=icon)
        else:
            self._desktop.notify(title, body)

    def _fire(self, title: str, body: str, record: Record) -> None:
        # The desktop toast is local: it shows ``body`` (the preview). The
        # keyless sinks are not end-to-end: they get the row's generic text.
        icon = self._icon_for(str(record.get("session_key") or "default"))
        sink_title, sink_body = str(record["title"]), str(record["body"])

        def work() -> None:
            self._show_desktop(title, body, icon)
            self._deliver_cloud(record, retry_on_fail=True)
            self._deliver_sinks(sink_title, sink_body)

        self._submit(work)

    def _submit(self, fn: Callable[[], Any]) -> None:
        if self._pool is None:
            fn()
            return
        try:
            self._pool.submit(fn)
        except RuntimeError:  # pool shut down
            pass

    def _client(self) -> httpx.Client:
        return self._http or httpx.Client(timeout=self._timeout)

    def _headers(self, session: SupabaseSession) -> dict[str, str]:
        return {
            "apikey": session.anon_key,
            "Authorization": f"Bearer {session.access_token}",
            "Content-Type": "application/json",
        }

    def _deliver_cloud(self, record: Record, *, retry_on_fail: bool) -> bool:
        session = self._session_provider()
        user_id = self._user_id_provider()
        if session is None or not session.supabase_url or not user_id:
            self._park(record, "no_session")
            return False
        row = {**record, "user_id": user_id}
        client = self._client()
        own_client = self._http is None
        try:
            try:
                inserted = self._insert_row(client, session, row)
            except _Unauthorized:
                try:
                    session.refresh()
                except Exception as exc:  # noqa: BLE001 — a refresh failure parks the record
                    self._log(f"notify: token refresh failed: {type(exc).__name__}")
                    self._park(record, "refresh_failed")
                    return False
                inserted = self._insert_row(client, session, row)
            if inserted is None:
                # Duplicate (unique key): the row exists. It was pushed only
                # when its ``pushed_at`` is set; an earlier try that inserted
                # the row and then failed on the function left it empty
                # (docs/research/AGENT_UX_2026-12-02.md, F5).
                existing = self._existing_row(client, session, user_id, str(row["run_id"]))
                if existing is None or existing.get("pushed_at"):
                    self.dropped_duplicates += 1
                    self._outbox.done(outbox_key(record))
                    return True
                inserted = str(existing.get("id") or "")
                if not inserted:
                    self.dropped_duplicates += 1
                    self._outbox.done(outbox_key(record))
                    return True
            outcome = self._call_function(client, session, inserted)
            if outcome != PUSH_SENT:
                # Nothing reached a device (no device registered yet, every
                # send failed): keep it and try again later.
                self._log(f"notify: push not delivered ({outcome}), parked")
                if retry_on_fail:
                    self._park(record, outcome)
                return False
            self.delivered += 1
            self._outbox.done(outbox_key(record))
            return True
        except Exception as exc:  # noqa: BLE001 — never let delivery raise
            # The class name only: a message can carry a URL with the user id.
            self._log(f"notify: cloud delivery failed: {type(exc).__name__}")
            if retry_on_fail:
                self._park(record, type(exc).__name__)
            return False
        finally:
            if own_client:
                client.close()

    def _insert_row(self, client: httpx.Client, session: SupabaseSession, row: dict) -> str | None:
        """Insert the row. Returns its id, or None when the unique key says it
        was already there (the function has already been called for it)."""
        url = f"{session.supabase_url.rstrip('/')}/rest/v1/{self.TABLE}"
        headers = {
            **self._headers(session),
            "Prefer": "return=representation,resolution=ignore-duplicates",
        }
        # The conflict target must be the run's unique key. Without it
        # PostgREST takes the primary key (``id``), the duplicate hits
        # ``cowork_run_notifications_run_once`` and comes back as 409 instead
        # of an empty list, and the record went back into the outbox forever.
        params = {"on_conflict": "user_id,run_id"}
        resp = client.post(url, headers=headers, params=params, content=json.dumps([row]))
        if resp.status_code == 401:
            raise _Unauthorized()
        if resp.status_code == 409:
            return None
        if resp.status_code == 400 and "preview_sealed" in row and "preview_sealed" in resp.text:
            # The column is not there yet (the migration is not applied): the
            # push still goes, with the generic text only.
            self._log("notify: preview_sealed column missing, sent without it")
            row = {k: v for k, v in row.items() if k != "preview_sealed"}
            resp = client.post(url, headers=headers, params=params, content=json.dumps([row]))
            if resp.status_code == 401:
                raise _Unauthorized()
            if resp.status_code == 409:
                return None
        resp.raise_for_status()
        data = resp.json()
        if isinstance(data, list) and data and isinstance(data[0], dict):
            return str(data[0].get("id") or "") or None
        return None

    def _existing_row(
        self, client: httpx.Client, session: SupabaseSession, user_id: str, run_id: str
    ) -> dict | None:
        """The stored row of a duplicate insert (``id``, ``pushed_at``), or
        ``None`` when it cannot be read."""
        url = f"{session.supabase_url.rstrip('/')}/rest/v1/{self.TABLE}"
        resp = client.get(
            url,
            headers=self._headers(session),
            params={
                "select": "id,pushed_at",
                "user_id": f"eq.{user_id}",
                "run_id": f"eq.{run_id}",
                "limit": "1",
            },
        )
        if resp.status_code == 401:
            raise _Unauthorized()
        resp.raise_for_status()
        data = resp.json()
        if isinstance(data, list) and data and isinstance(data[0], dict):
            return data[0]
        return None

    def _call_function(self, client: httpx.Client, session: SupabaseSession, notification_id: str) -> str:
        """Ask ``notify-run`` to push the row. Returns :data:`PUSH_SENT` when
        at least one device got it (or it was pushed before), else why not."""
        url = f"{session.supabase_url.rstrip('/')}/functions/v1/{self.FUNCTION}"
        resp = client.post(
            url,
            headers=self._headers(session),
            content=json.dumps({"notification_id": notification_id}),
        )
        if resp.status_code == 401:
            raise _Unauthorized()
        resp.raise_for_status()
        try:
            answer = resp.json()
        except ValueError:
            return PUSH_SENT  # an old function with no body: trust the 2xx
        if not isinstance(answer, dict):
            return PUSH_SENT
        if answer.get("already_pushed") is True:
            return PUSH_SENT
        if answer.get("no_devices") is True:
            return PUSH_NO_DEVICES
        sent = answer.get("sent")
        failed = answer.get("failed")
        if isinstance(sent, int) and sent > 0:
            return PUSH_SENT
        if isinstance(failed, int) and failed > 0:
            return PUSH_ALL_FAILED
        # ``sent: 0, failed: 0`` from an old function means "no device"; it
        # has set ``pushed_at`` already, so a retry ends as already pushed.
        return PUSH_NO_DEVICES if sent == 0 else PUSH_SENT

    def _deliver_sinks(self, title: str, body: str) -> None:
        """Optional keyless channels. Same generic text, best-effort."""
        client = self._client()
        own_client = self._http is None
        try:
            if self._ntfy_topic:
                try:
                    client.post(
                        f"https://ntfy.sh/{self._ntfy_topic}",
                        headers={"Title": title},
                        content=body.encode(),
                    )
                except Exception:  # noqa: BLE001
                    pass
            if self._webhook_url:
                try:
                    client.post(
                        self._webhook_url,
                        headers={"Content-Type": "application/json"},
                        content=json.dumps({"title": title, "body": body}),
                    )
                except Exception:  # noqa: BLE001
                    pass
        finally:
            if own_client:
                client.close()

    def _park(self, record: Record, error: str | None = None) -> None:
        try:
            self._outbox.park(outbox_key(record), record, error=error)
        except Exception as exc:  # noqa: BLE001 — a store error must not raise into a run
            self._log(f"notify: could not park a push: {type(exc).__name__}")


class _Unauthorized(Exception):
    """The user token was rejected (401): refresh once and retry."""
