"""The Docker box tells the system prompt its mount point (2026-12-05:
the prompt named the host path and the agent cd-ed into nothing)."""

HOST = "/home/user/.local/share/chuk-agents/agents/local-Song-16-1-b2"


def test_docker_environment_reports_its_mount_point():
    from chuk_agents_sandbox.docker import CONTAINER_WORKSPACE, DockerEnvironment

    assert DockerEnvironment.prompt_workspace.fget is not None
    env = DockerEnvironment.__new__(DockerEnvironment)
    env._workspace = HOST
    assert env.prompt_workspace == CONTAINER_WORKSPACE
    env._workspace = None
    assert env.prompt_workspace is None
