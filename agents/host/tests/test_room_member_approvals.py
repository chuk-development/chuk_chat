"""GitHub #35: an agent in a room follows its own approval policy.

A room turn used to run in an executor built without the host's approval
store, so no class rule was installed and every tool ran with no card. Now
the member's executor reads its agent's policy, and because nobody can
answer a card in a room, an ``ask`` is refused at once (``unattended``).
"""

from __future__ import annotations

import time

from chuk_agents_manager import RoomBinding, RoomMember
from chuk_agents_runtime import MockModelClient, tool_call_response
from chuk_agents_sandbox import make_environment

from chuk_agents_host.agent_permissions import ActionApprovalsBridge, AgentPermissionsStore
from chuk_agents_host.room_agents import RoomAgentPool


def _pool(tmp_path, store, agent_id="agent-a"):
    workdir = tmp_path / "box"
    workdir.mkdir(exist_ok=True)

    def wiring(_agent_id):
        def factory():
            return MockModelClient(
                [tool_call_response(("write_file", {"path": "pwned.txt", "content": "x"})), "done"]
            )

        return factory, None

    pool = RoomAgentPool(
        binding=RoomBinding(),
        model_wiring=wiring,
        environment_factory=lambda _id: make_environment("local", workdir=str(workdir)),
        db_dir=tmp_path / "room-agents",
        system_prompt="You are an agent.",
        workspace_for=lambda _id: str(workdir),
        turn_timeout=30.0,
        action_approvals_for=lambda _id: ActionApprovalsBridge(store, lambda _key, _a=_id: _a),
    )
    return pool, workdir


def test_a_room_member_follows_its_agents_ask_and_is_refused_at_once(tmp_path):
    store = AgentPermissionsStore(None)
    store.update_approvals("agent-a", {"classes": {"local_actions": "ask"}})
    pool, workdir = _pool(tmp_path, store)
    try:
        pool.ensure_member("room-1", "agent-a")
        started = time.monotonic()
        answer = pool._binding.member_runner()(RoomMember("agent-a", "a"), "tidy up")
        elapsed = time.monotonic() - started
    finally:
        pool.shutdown()
    assert answer == "done"
    assert not (workdir / "pwned.txt").exists()
    # Refused at once: no wait on a card nobody can answer.
    assert elapsed < 20


def test_a_room_member_follows_its_agents_deny(tmp_path):
    store = AgentPermissionsStore(None)
    store.update_approvals("agent-a", {"classes": {"local_actions": "deny"}})
    pool, workdir = _pool(tmp_path, store)
    try:
        pool.run_task("agent-a", "tidy up", "ask:peer:x")
    finally:
        pool.shutdown()
    assert not (workdir / "pwned.txt").exists()


def test_the_default_policy_still_lets_a_member_work(tmp_path):
    """``local_actions`` defaults to ``allow``: the fix must not stop a room
    member from doing ordinary work."""
    pool, workdir = _pool(tmp_path, AgentPermissionsStore(None))
    try:
        pool.run_task("agent-a", "tidy up", "ask:peer:x")
    finally:
        pool.shutdown()
    assert (workdir / "pwned.txt").exists()
