"""Two hosts on one workspace refresh the same connector sign-ins and kill
them (CHAT-385). ``agents-host run`` holds a lock on the workspace."""

from __future__ import annotations

import subprocess
import sys

from chuk_agents_host import cli


def test_a_second_host_on_the_same_workspace_is_refused(tmp_path):
    first = cli._single_host_lock(tmp_path)  # noqa: SLF001
    assert first not in (None, False)
    # Another process tries the same workspace.
    code = (
        "import sys; from pathlib import Path; from chuk_agents_host import cli; "
        "print(cli._single_host_lock(Path(sys.argv[1])))"
    )
    out = subprocess.run(
        [sys.executable, "-c", code, str(tmp_path)], capture_output=True, text=True, timeout=60
    )
    assert out.stdout.strip() == "False", out.stderr
    other = tmp_path / "other"
    out = subprocess.run(
        [sys.executable, "-c", code, str(other)], capture_output=True, text=True, timeout=60
    )
    assert out.stdout.strip() not in ("False", "None"), out.stderr
    first.close()
    cli._HOST_LOCK = None  # noqa: SLF001


def test_status_lists_sign_ins_without_tokens(tmp_path):
    from chuk_agents_runtime.mcp_client import HTTP, MCPServerConfig, OAuthGrantStore

    from chuk_agents_host.identity import load_or_create_identity
    from chuk_agents_host.secrets_key import mcp_grants_at_rest_key

    key = mcp_grants_at_rest_key(load_or_create_identity(tmp_path / "host_device.key"))
    OAuthGrantStore(tmp_path / "mcp-grants.json", key=key).sync(
        MCPServerConfig(
            name="Fastmail",
            transport=HTTP,
            url="https://api.fastmail.example/mcp",
            auth_token="secret-at",
            oauth={"token_endpoint": "https://x/token", "client_id": "c", "refresh_token": "secret-rt"},
        )
    )
    lines = cli._mcp_grant_lines(tmp_path)  # noqa: SLF001
    text = "\n".join(lines)
    assert "Fastmail" in text and " ok " in text
    assert "secret" not in text
