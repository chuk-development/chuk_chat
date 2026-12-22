"""The app's topic memory frames (docs/agents/TOPIC_MEMORY.md, "Wire frames").

``memory_topics``, ``memory_topic``, ``memory_search`` and ``memory_edit``
come sealed from the paired app, on the same way as ``memory_import``. Each
gets one terminal ``<type>_result`` with the ``agent_id`` and the
``request_id`` of the request. ``memory_changed`` is a push.

Nothing here logs content.
"""

from __future__ import annotations

from collections.abc import Callable
from typing import Any

FRAMES = ("memory_topics", "memory_topic", "memory_search", "memory_edit")
CHANGED = "memory_changed"
#: Named in ``host_route.capabilities``; the app sends the frames only then.
CAPABILITY = "topic_memory"

MAX_TEXT_CHARS = 2_000
MAX_CHANGES = 50
SEARCH_LIMIT = 20
#: The search of the app waits for a person who looks at the screen.
SEARCH_SECONDS = 8.0


#: What the app shows for a change. Each other op is an update.
_KINDS = {"new": "added", "detail": "added", "late": "added", "move": "moved", "split": "moved"}


class _Refused(ValueError):
    """The message is for the user."""


def fact_json(fact: Any) -> dict[str, Any]:
    out = {
        "id": fact.id, "text": fact.text, "path": fact.path, "date": fact.date,
        "source_kind": fact.source_kind, "source_title": fact.source_title, "quote": fact.quote,
    }
    more = {"until": fact.until, "replaced_by": fact.replaced_by, "conflict_with": fact.conflict_with}
    return {**out, **{k: v for k, v in more.items() if v}}


def _change_json(change: Any) -> dict[str, Any]:
    out = {
        "id": change.id, "at": change.at, "kind": _KINDS.get(change.op, "updated"),
        "path": change.paths[0] if change.paths else "", "text": change.after or "",
    }
    return {**out, "before": change.before} if change.before else out


def _text(payload: dict, key: str, limit: int = MAX_TEXT_CHARS) -> str:
    value = payload.get(key)
    if not isinstance(value, str) or not value.strip():
        raise _Refused(f"{key} is required")
    if len(value) > limit:
        raise _Refused(f"{key} is too long, the limit is {limit} characters")
    return value.strip()


class TopicMemoryFrames:
    """``workspace_for(agent_id)`` is ``None`` for an agent that this host
    does not keep. ``service()`` is ``None`` while the switch is off."""

    def __init__(
        self,
        workspace_for: Callable[[str], str | None],
        service: Callable[[], Any],
        *,
        log: Callable[[str], None] | None = None,
    ) -> None:
        self._workspace_for = workspace_for
        self._service = service
        self._log = log or (lambda _line: None)

    def handle_frame(self, payload: Any) -> dict[str, Any]:
        """One answer frame. Never raises."""
        payload = payload if isinstance(payload, dict) else {}
        kind = payload.get("type")
        kind = kind if kind in FRAMES else FRAMES[0]
        answer: dict[str, Any] = {"type": f"{kind}_result"}
        for key in ("agent_id", "request_id"):
            answer[key] = payload[key] if isinstance(payload.get(key), str) else ""
        try:
            return {**answer, "ok": True, **self._answer(kind, answer["agent_id"], payload)}
        except (ValueError, TimeoutError) as exc:  # TopicMemoryError is a ValueError
            return {**answer, "ok": False, "error": str(exc)}
        except Exception as exc:  # noqa: BLE001 — an answer, never a dead frame
            self._log(f"[topic-memory] {kind} failed: {type(exc).__name__}")
            return {**answer, "ok": False, "error": "The memory could not be read. Try again."}

    def _answer(self, kind: str, agent_id: str, payload: dict) -> dict[str, Any]:
        service = self._service()
        if service is None:
            raise _Refused("The topic memory is off on this computer.")
        try:
            workspace = self._workspace_for(agent_id) if agent_id else None
        except Exception:  # noqa: BLE001 — an unknown agent, not a dead hook
            workspace = None
        if not workspace:
            raise _Refused("this host does not keep that agent")
        if kind == "memory_topics":
            return self._topics(service, workspace)
        if kind == "memory_topic":
            from chuk_agents_runtime.topic_service import synced

            path = _text(payload, "path", 300)
            detail = service.call(workspace, lambda m: synced(m, lambda: m.topic(path)))
            return {
                "path": detail.path, "title": detail.title, "summary": detail.summary,
                "facts": [fact_json(f) for f in detail.facts], "history": [fact_json(f) for f in detail.history],
            }
        if kind == "memory_search":
            query = _text(payload, "query")
            # Only facts with a topic: the app opens and edits what it finds.
            facts = service.recall(workspace, query, limit=SEARCH_LIMIT, timeout=SEARCH_SECONDS, old=False)
            return {"facts": [fact_json(f) for f in facts]}
        self._edit(service, workspace, payload)
        return {}

    def _topics(self, service: Any, workspace: str) -> dict[str, Any]:
        from chuk_agents_runtime.topic_service import conflicts, synced

        def read(memory: Any) -> dict[str, Any]:
            # An undone change and the undo itself are no news for the user.
            changes = [c for c in memory.recent_changes(MAX_CHANGES * 2) if not c.undone and c.op != "undo"]
            return {
                "topics": [
                    {"path": t.path, "title": t.title, "summary": t.summary, "fact_count": t.fact_count,
                     "updated_at": t.updated_at}
                    for t in memory.tree()
                ],
                "changes": [_change_json(c) for c in changes[:MAX_CHANGES]],
                "conflicts": [{"facts": [fact_json(a), fact_json(b)]} for a, b in conflicts(memory)],
            }

        out = service.call(workspace, lambda m: synced(m, lambda: read(m)))
        progress = service.import_progress(workspace)
        return {**out, **({"import": progress} if progress else {})}

    def _edit(self, service: Any, workspace: str, payload: dict) -> None:
        from chuk_agents_runtime.topic_service import path_of, resolve_conflict

        op, ident = payload.get("op"), _text(payload, "id", 64)
        text = _text(payload, "text") if op == "edit" else ""
        path = _text(payload, "path", 300) if op == "move" else ""

        async def run(memory: Any) -> set[str]:
            if op == "undo":
                change = next((c for c in memory.recent_changes(500) if c.id == ident), None)
                await memory.undo(ident)
                return set(change.paths) if change else set()
            if op in ("resolve", "keep_both"):
                return await resolve_conflict(memory, ident, keep_both=op == "keep_both")
            old = path_of(memory, ident)
            if op == "edit":
                return {old, (await memory.edit_fact(ident, text)).path}
            if op == "move":
                return {old, (await memory.move_fact(ident, path)).path}
            raise AssertionError(op)

        if op not in ("edit", "forget", "move", "undo", "resolve", "keep_both"):
            raise _Refused("unknown op")
        if op == "forget":
            paths = {service.forget(workspace, ident)[0]}
        else:
            paths = service.call(workspace, run)
        service.changed(workspace, paths - {""})
