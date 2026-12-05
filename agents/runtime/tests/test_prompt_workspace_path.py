"""The system prompt names the workspace as the tools see it.

2026-12-05: the Song agent's prompt said "Your working directory is
`/home/user/.local/share/chuk-agents/agents/...`", but its tools ran in a
Docker box where that directory is `/workspace`. The agent `cd`-ed into the
host path, failed, and lost a model round per attempt.
"""

from chuk_agents_runtime.runtime import (
    _compose_upgrades,
    _prompt_workspace,
    _workspace_path_upgrade,
)

HOST = "/home/user/.local/share/chuk-agents/agents/local-Song-16-1-b2"


class _Box:
    prompt_workspace = "/workspace"


class _Local:
    pass


def test_a_container_names_its_mount_point():
    assert _prompt_workspace(_Box(), HOST) == "/workspace"


def test_a_local_environment_keeps_the_host_path():
    assert _prompt_workspace(_Local(), HOST) == HOST


def test_no_workspace_stays_none():
    assert _prompt_workspace(_Box(), None) is None


def test_a_frozen_prompt_from_before_is_rewritten():
    upgrade = _workspace_path_upgrade(HOST, "/workspace")
    frozen = f"# Workspace\n\nYour working directory is `{HOST}`. Use relative paths."
    out = upgrade(frozen)
    assert "`/workspace`" in out and HOST not in out
    assert upgrade(out) == out  # stable: the cached prefix does not churn


def test_no_rewrite_when_the_paths_agree():
    assert _workspace_path_upgrade(HOST, HOST) is None
    assert _compose_upgrades(None, None) is None


def test_upgrades_chain_in_order():
    run = _compose_upgrades(lambda p: p + "a", None, lambda p: p + "b")
    assert run("x") == "xab"
