"""2026-12-07, Song agent: one reel took 89 s and 10 rounds instead of ~20 s.

1. The history held song-identify v1 (loaded days earlier), so the model
   ignored v2's one-command script. The model now sees the SKILL.md on disk.
2. After ``cd tmp/reel`` the next commands ran there and the model did not
   know it. A result now names the directory when it is not the root.
"""

from __future__ import annotations

from chuk_agents_runtime.skills import SKILL_BODY_PREFIX, load_skills
from chuk_agents_runtime import LocalEnvironment
from chuk_agents_runtime.tools import make_run_command_handler


def _skill(root, name, body):
    d = root / name
    d.mkdir(parents=True, exist_ok=True)
    (d / "SKILL.md").write_text(f"---\nname: {name}\ndescription: Does a thing.\n---\n\n{body}\n")


def test_an_old_skill_body_reaches_the_model_as_the_current_file(tmp_path):
    root = tmp_path / "skills"
    _skill(root, "song-identify", "# v1\n\nwrite your own pipeline")
    old = load_skills(root)
    old.activate("song-identify")
    stored = old.pending_context()[0]
    assert "v1" in stored["content"]

    # Two days later the skill file is v2; a new task loads the library again.
    _skill(root, "song-identify", "# v2\n\nrun the one script")
    new = load_skills(root)
    seen = new.refresh_row(stored)
    assert seen["content"].startswith(SKILL_BODY_PREFIX + "song-identify")
    assert "run the one script" in seen["content"]
    assert "write your own pipeline" not in seen["content"]
    assert stored["content"] != seen["content"]  # the stored row is not touched


def test_an_unchanged_skill_row_is_the_same_object(tmp_path):
    """The cached prefix must not move when nothing changed."""
    root = tmp_path / "skills"
    _skill(root, "deploy", "# steps")
    library = load_skills(root)
    library.activate("deploy")
    row = library.pending_context()[0]
    assert library.refresh_row(row) is row


def test_other_rows_and_unknown_skills_pass_through(tmp_path):
    root = tmp_path / "skills"
    _skill(root, "deploy", "# steps")
    library = load_skills(root)
    user = {"role": "user", "content": "hi"}
    gone = {"role": "user", "content": f"{SKILL_BODY_PREFIX}removed\n\nold"}
    tool = {"role": "tool", "content": f"{SKILL_BODY_PREFIX}deploy"}
    for row in (user, gone, tool):
        assert library.refresh_row(row) is row


class _Shell(LocalEnvironment):
    """The real sandboxes keep the directory of a ``cd``; this stand-in only
    reports it, so the test sets where the shell stands."""

    root = "/workspace"
    cwd = "/workspace"


def test_a_result_names_the_directory_after_a_cd():
    env = _Shell()
    handler = make_run_command_handler(env, None, None)

    assert "cwd" not in handler(command="echo hi", description="echo")
    env.cwd = "/workspace/tmp/reel"
    moved = handler(command="echo hi", description="echo")
    assert moved["cwd"] == "/workspace/tmp/reel"
    assert list(moved)[-1] == "exit_code"
    env.cwd = "/workspace/"
    assert "cwd" not in handler(command="echo hi", description="echo")


def test_an_environment_without_a_directory_says_nothing():
    out = make_run_command_handler(LocalEnvironment(), None, None)(command="echo hi", description="echo")
    assert "cwd" not in out
