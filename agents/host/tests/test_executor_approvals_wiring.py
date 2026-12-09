"""Every executor the host builds carries the approval policy (GitHub #35).

An ``Executor`` without ``action_approvals`` runs every tool with no card, and
nothing fails loudly. This check reads the host's source: each ``Executor(``
or ``TaskServer(`` call must pass ``action_approvals=`` explicitly. A new
executor that forgets it fails here instead of in a security report.
"""

from __future__ import annotations

import ast
from pathlib import Path

SRC = Path(__file__).resolve().parents[1] / "src" / "chuk_agents_host"
BUILDERS = {"Executor", "TaskServer"}


def _calls():
    for path in sorted(SRC.rglob("*.py")):
        tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
        for node in ast.walk(tree):
            if not isinstance(node, ast.Call):
                continue
            func = node.func
            name = func.id if isinstance(func, ast.Name) else getattr(func, "attr", None)
            if name in BUILDERS:
                yield path, node


def test_every_executor_the_host_builds_passes_action_approvals():
    calls = list(_calls())
    assert calls, "no Executor/TaskServer call found: the check reads the wrong tree"
    missing = [
        f"{path.relative_to(SRC.parent)}:{node.lineno}"
        for path, node in calls
        if not any(kw.arg == "action_approvals" for kw in node.keywords)
        and not any(kw.arg is None for kw in node.keywords)  # **kwargs: checked by hand
    ]
    assert not missing, (
        "an executor without action_approvals runs every tool with no card "
        f"(GitHub #35): {missing}"
    )
