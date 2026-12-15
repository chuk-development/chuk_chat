"""``create_sidekicks`` through the executor (CHAT-303, docs/WIRE_CONTRACT.md,
"Create sidekicks"): ONE ``approval_request`` with ``action_class:
create_agents`` for the whole batch; on yes every agent is an
``agent_create`` with its persona as template, the new ``agent_list`` is
pushed and each first task starts in the new agent's own thread; on no
nothing is created."""

from __future__ import annotations

import threading
import time
from types import SimpleNamespace

from chuk_agents_runtime import MockModelClient
from chuk_agents_sandbox import LocalEnvironment

from chuk_agents_executor import Executor, loopback_pair
from chuk_agents_executor.executor import is_agent_session_key, mint_agent_id, sidekick_summary

from wiring import paired_channel


class _Names:
    """Stands in for the host's name store behind ``_on_agent_frame``."""

    def __init__(self) -> None:
        self.names = {"local:lead:0:1": "Lead"}
        self.seen: list[dict] = []

    def hook(self, payload: dict):
        self.seen.append(payload)
        if payload.get("type") == "agent_create":
            self.names[payload["agent_id"]] = payload["name"]
        return {
            "type": "agent_list",
            "agents": [{"agent_id": k, "name": v, "host": False} for k, v in self.names.items()],
            "deleted": [],
        }


def _executor(tmp_path, names: _Names, **extra) -> Executor:
    workspace = tmp_path / "ws"
    workspace.mkdir(exist_ok=True)
    channel = paired_channel()
    _, executor_ep = loopback_pair()
    return Executor(
        name="sidekicks",
        endpoint=executor_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=LocalEnvironment(workdir=str(workspace)),
        db_path=str(tmp_path / "state.db"),
        model_factory=lambda: MockModelClient(["unused"]),
        workspace=str(workspace),
        on_agent_frame=names.hook,
        **extra,
    )


def _no_kill() -> SimpleNamespace:
    return SimpleNamespace(interrupted=lambda: False, estop_engaged=lambda: False)


BATCH = [
    {"name": "QA", "role": "Finds bugs", "persona": "You are a QA tester.", "first_task": "Plan the test pass"},
    {"name": "Sound", "role": "Makes sounds", "persona": "You are a sound designer."},
]


def _run(executor: Executor, decision: dict):
    """Create on a worker thread, answer the one card with ``decision``."""
    sent: list[dict] = []
    pushed: list[dict] = []
    tasks: list[tuple[str, str, dict]] = []
    executor._event = lambda rid, payload: sent.append(payload)  # type: ignore[method-assign]
    executor.emit_host_payload = lambda payload, sealer: pushed.append(payload) or True  # type: ignore[method-assign]
    executor.submit_task = lambda key, prompt, meta=None: tasks.append((key, prompt, meta)) or "run"  # type: ignore[method-assign]
    out: list[dict] = []
    worker = threading.Thread(
        target=lambda: out.append(
            executor._create_sidekicks("req-1", _no_kill(), "local:lead:0:1", BATCH, "two hires")
        )
    )
    worker.start()
    deadline = time.monotonic() + 5
    while not sent and time.monotonic() < deadline:
        time.sleep(0.01)
    assert sent, "no approval_request was sent"
    executor._resolve_approval({"approval_id": sent[0]["approval_id"], **decision})
    worker.join(5)
    return sent, pushed, tasks, out[0]


def test_one_card_then_every_agent_the_list_and_the_first_task(tmp_path):
    names = _Names()
    executor = _executor(tmp_path, names)
    sent, pushed, tasks, result = _run(executor, {"approved": True, "scope": "once"})
    cards = [p for p in sent if p.get("type") == "approval_request"]
    assert len(cards) == 1
    card = cards[0]
    assert card["action"] == "action_approval"
    assert card["action_class"] == "create_agents"
    assert card["options"] == ["once", "deny"]
    assert card["summary"] == "Create 2 sidekicks: QA, Sound"
    assert card["details"]["count"] == 2
    assert card["details"]["reason"] == "two hires"
    assert [s["name"] for s in card["details"]["sidekicks"]] == ["QA", "Sound"]
    assert card["details"]["sidekicks"][0]["first_task"] == "Plan the test pass"

    creates = [p for p in names.seen if p.get("type") == "agent_create"]
    assert [c["name"] for c in creates] == ["QA", "Sound"]
    assert creates[0]["template"] == {"id": "sidekick", "persona": "You are a QA tester."}
    assert all(is_agent_session_key(c["agent_id"]) for c in creates)

    assert result["ok"] is True
    assert [c["name"] for c in result["created"]] == ["QA", "Sound"]
    # The roster push carries the new agents.
    assert pushed and pushed[-1]["type"] == "agent_list"
    assert {a["name"] for a in pushed[-1]["agents"]} == {"Lead", "QA", "Sound"}
    # Only QA has a first task; it runs in QA's own thread.
    assert tasks == [(creates[0]["agent_id"], "Plan the test pass", {"origin": "automation"})]
    assert result["created"][0]["first_task_started"] is True


def test_a_no_creates_nothing(tmp_path):
    names = _Names()
    executor = _executor(tmp_path, names)
    _, pushed, tasks, result = _run(executor, {"approved": False})
    assert result == {"ok": False, "denied": True}
    assert not [p for p in names.seen if p.get("type") == "agent_create"]
    assert pushed == [] and tasks == []


def test_backend_only_for_an_agents_own_thread_with_a_name_store(tmp_path):
    run = SimpleNamespace(profile=None, kill=_no_kill())
    executor = _executor(tmp_path, _Names())
    assert executor._sidekick_backend(run, "r", "local:lead:0:1") is not None
    assert executor._sidekick_backend(run, "r", "default") is None
    assert executor._sidekick_backend(run, "r", "room:abc") is None
    unattended = _executor(tmp_path, _Names(), approvals_unattended=True)
    assert unattended._sidekick_backend(run, "r", "local:lead:0:1") is None


def test_summary_and_ids():
    many = [{"name": f"Bot {i}"} for i in range(7)]
    assert sidekick_summary(many) == "Create 7 sidekicks: Bot 0, Bot 1, Bot 2, Bot 3, Bot 4 and 2 more"
    assert sidekick_summary([{"name": "QA"}]) == "Create 1 sidekick: QA"
    agent_id = mint_agent_id(" QA ", 3)
    assert agent_id.startswith("local:QA:3:") and is_agent_session_key(agent_id)


# -- set_appearance (CHAT-303) ----------------------------------------------


def test_appearance_frame_carries_only_what_changed(tmp_path):
    import base64

    executor = _executor(tmp_path, _Names())
    pushed: list[dict] = []
    executor.emit_host_payload = lambda payload, sealer: pushed.append(payload) or True  # type: ignore[method-assign]
    assert executor._appearance_backend("default") is None
    backend = executor._appearance_backend("local:lead:0:1")
    assert backend.apply(round=True, picture=None, clear_picture=False) == {"ok": True, "pushed": True}
    assert pushed[-1] == {"type": "agent_appearance", "agent_id": "local:lead:0:1", "round": True}
    backend.apply(round=None, picture=("image/png", b"\x89PNG..."), clear_picture=False)
    assert pushed[-1]["picture"] == {
        "mime": "image/png",
        "data": base64.b64encode(b"\x89PNG...").decode(),
    }
    assert "round" not in pushed[-1]
    backend.apply(round=False, picture=None, clear_picture=True)
    assert pushed[-1] == {
        "type": "agent_appearance",
        "agent_id": "local:lead:0:1",
        "round": False,
        "picture": None,
    }


def test_appearance_reads_only_files_in_the_agents_workspace(tmp_path):
    executor = _executor(tmp_path, _Names())
    backend = executor._appearance_backend("local:lead:0:1")
    root = executor._workspace_for("local:lead:0:1")
    from pathlib import Path

    (Path(root) / "face.png").write_bytes(b"x")
    assert backend.resolve("face.png") == (Path(root) / "face.png").resolve()
    assert backend.resolve(str(Path(root) / "face.png")) == (Path(root) / "face.png").resolve()
    assert backend.resolve("../../etc/passwd") is None
    assert backend.resolve("/etc/passwd") is None
