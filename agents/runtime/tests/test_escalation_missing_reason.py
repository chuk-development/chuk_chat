"""CHAT-269: ``sandbox_permissions`` without a ``justification`` costs no
model round when the sandbox withholds none of the names; it still refuses
when a real widening would need the user's yes."""

from __future__ import annotations

from chuk_agents_runtime.environment import ProcessResult
from chuk_agents_runtime.escalation import MISSING_JUSTIFICATION, parse_escalation
from chuk_agents_runtime.tools import make_run_command_handler, make_run_python_handler


class _Box:
    def __init__(self, withheld=()):
        self._withheld = tuple(withheld)
        self.plain: list[str] = []
        self.escalated: list[str] = []

    def withheld_permissions(self):
        return self._withheld

    def run_bash(self, cmd, *, timeout=120, internal=False, env=None):
        self.plain.append(cmd)
        return ProcessResult(stdout="ok", stderr="", exit_code=0)

    def run_python(self, code, *, timeout=120, env=None):
        self.plain.append(code)
        return ProcessResult(stdout="ok", stderr="", exit_code=0)

    def run_escalated(self, cmd, *, grant, timeout=120, env=None):
        self.escalated.append(cmd)
        return ProcessResult(stdout="ok", stderr="", exit_code=0)


class _Gate:
    def __init__(self):
        self.asked = []

    def __call__(self, request):
        self.asked.append(request)
        return True


def test_parse_keeps_the_names_and_the_error():
    asked = parse_escalation(["workspace_write", "network"], None)
    assert asked.error == MISSING_JUSTIFICATION
    assert asked.requested == ("network", "workspace_write")
    # Unknown names are never forgiven.
    assert parse_escalation(["root"], None).requested == ()


def test_not_withheld_runs_as_usual_without_a_reason():
    box, gate = _Box(withheld=()), _Gate()
    run = make_run_command_handler(box, escalation_ask=gate)
    out = run(command="ls", description="List files", sandbox_permissions=["network", "workspace_write"])
    assert box.plain == ["ls"] and box.escalated == [] and gate.asked == []
    assert out.get("ok") is not False
    assert "ignored" in out["note"]


def test_withheld_still_refuses_without_a_reason():
    box, gate = _Box(withheld=("network",)), _Gate()
    run = make_run_command_handler(box, escalation_ask=gate)
    out = run(command="curl x", description="Fetch", sandbox_permissions=["network"])
    assert out["ok"] is False and out["error"] == MISSING_JUSTIFICATION
    assert box.plain == [] and box.escalated == [] and gate.asked == []


def test_unknown_name_without_reason_still_refuses():
    box = _Box(withheld=())
    run = make_run_command_handler(box, escalation_ask=_Gate())
    out = run(command="ls", description="List", sandbox_permissions=["root"])
    assert out["ok"] is False and box.plain == []


def test_python_gets_the_same_tolerance():
    box = _Box(withheld=())
    run = make_run_python_handler(box, escalation_ask=_Gate())
    out = run(code="print(1)", description="Print one", sandbox_permissions=["workspace_write"])
    assert box.escalated == [] and out.get("ok") is not False
