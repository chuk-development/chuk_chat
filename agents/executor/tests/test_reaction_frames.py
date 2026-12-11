"""CHAT-288: the agent's ``reaction`` frame and the task's ``reactions`` field
(docs/REACTIONS.md, docs/WIRE_CONTRACT.md "Reactions")."""

from __future__ import annotations

from chuk_agents_executor.executor import _AgentReaction


class _FakeExecutor:
    def __init__(self, fail: bool = False) -> None:
        self.frames: list[tuple[str, str, dict]] = []
        self.fail = fail

    def _emit_persisted(self, request_id: str, session_key: str, payload: dict) -> None:
        if self.fail:
            raise OSError("store gone")
        self.frames.append((request_id, session_key, payload))


def test_reaction_frame_shape_and_persisted():
    fake = _FakeExecutor()
    backend = _AgentReaction(fake, "req-1", "local:agent-1", "run-9")
    assert backend.react("👀") == {"ok": True}
    assert len(fake.frames) == 1
    request_id, session_key, payload = fake.frames[0]
    assert (request_id, session_key) == ("req-1", "local:agent-1")
    sent_at = payload.pop("sent_at")
    assert isinstance(sent_at, float)
    assert payload == {
        "type": "reaction",
        "emoji": "👀",
        "target": "user",
        "session_key": "local:agent-1",
        "run_id": "run-9",
    }


def test_reaction_frame_failure_is_a_tool_error_not_a_crash():
    backend = _AgentReaction(_FakeExecutor(fail=True), "r", "local:a", "run")
    result = backend.react("👍")
    assert result["ok"] is False
    assert "OSError" in result["error"]
