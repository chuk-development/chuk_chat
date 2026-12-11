"""agents/toolset.toml — one toolset list for both install modes (CHAT-282).

These tests fail when the two modes drift apart:

* an entry in one mode only without a ``gap`` id, or a gap id without a row
  in docs/agents/INSTALL_MODES.md;
* a pin in a list that is not the pin in ``[pins]``, or a pin that differs
  from the Dockerfiles and the local browser;
* a package in the docker image or on the Cloud Computer box that the list
  does not have.

Nothing here touches the network or the machine.
"""

from __future__ import annotations

import ast
import importlib.util
import re
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parents[3]
TOOLSET = REPO_ROOT / "agents" / "toolset.toml"
TOOLSET_PY = REPO_ROOT / "scripts" / "agents-toolset.py"
DOC = REPO_ROOT / "docs" / "agents" / "INSTALL_MODES.md"
DOCKERFILE = REPO_ROOT / "agents" / "sandbox" / "docker" / "Dockerfile"
DOCKERFILE_BROWSER = REPO_ROOT / "agents" / "sandbox" / "docker" / "Dockerfile.browser"
BOX_CLOUD_INIT = REPO_ROOT.parent / "api_server" / "services" / "cloud_box" / "cloud_init.py"


def _load_reader():
    spec = importlib.util.spec_from_file_location("agents_toolset", TOOLSET_PY)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


ts = _load_reader()


@pytest.fixture(scope="module")
def data() -> dict:
    return ts.load(TOOLSET)


def _alternatives(names) -> set[str]:
    out: set[str] = set()
    for name in names:
        out.update(part.strip() for part in name.split("|"))
    return out


def _provided(data: dict) -> set[str]:
    """apt names that a [[binary]] or [[runtime]] entry stands for."""
    out: set[str] = set()
    for kind in ("binary", "runtime"):
        for entry in data.get(kind, []):
            out.update(entry.get("provides", []))
    return out


def _dist(spec: str) -> str:
    """``pandas==3.0.5`` -> ``pandas``; ``markitdown[all]`` -> ``markitdown``."""
    return re.split(r"[\[=<>@ ]", spec, maxsplit=1)[0].lower()


def _pinned(specs, name: str) -> str | None:
    for spec in specs:
        if _dist(spec) == name.lower() and "==" in spec:
            return spec.split("==", 1)[1]
    return None


def _dockerfile_args(path: Path) -> dict[str, str]:
    return dict(re.findall(r"^ARG ([A-Z_]+)=(\S+)$", path.read_text(encoding="utf-8"), re.M))


def _dockerfile_apt(path: Path) -> set[str]:
    text = path.read_text(encoding="utf-8")
    out: set[str] = set()
    for block in re.findall(r"apt-get install -y --no-install-recommends(.*?);", text, re.S):
        out.update(re.findall(r"^\s+([a-z0-9][a-z0-9.+-]+)\s*\\?$", block, re.M))
        out.update(re.findall(r"\b([a-z0-9][a-z0-9.+-]+)\s*$", block.strip().splitlines()[0]))
    return out


# --------------------------------------------------------------- the list


def test_the_list_parses_and_has_a_version(data):
    assert data["schema"] == 1
    assert re.fullmatch(r"\d{4}\.\d{2}\.\d{2}\.\d+", data["version"])


@pytest.mark.parametrize("kind", ["apt", "pip", "uv_tool", "npm"])
def test_no_package_is_listed_twice(data, kind):
    seen: list[str] = []
    for entry in data.get(kind, []):
        seen.extend(entry.get("packages", []))
    dupes = sorted({n for n in seen if seen.count(n) > 1})
    assert not dupes, f"listed twice in [[{kind}]]: {dupes}"


def test_every_one_mode_entry_names_a_gap(data):
    missing = [g for g in ts.gaps(data) if not g["gap"]]
    assert not missing, f"in one mode only, but no gap id: {missing}"


def test_every_gap_id_is_documented(data):
    doc = DOC.read_text(encoding="utf-8")
    for gap in ts.gaps(data):
        assert f"| `{gap['gap']}` |" in doc, f"gap {gap['gap']!r} has no row in {DOC.name}"


@pytest.mark.parametrize("kind", ["apt", "pip", "uv_tool", "npm"])
def test_both_modes_have_the_same_list_except_documented_gaps(data, kind):
    """The parity check: a tool in one mode's list but not in the other fails,
    unless its entry carries a gap id."""
    native = set(ts.packages(data, kind, "native"))
    docker = set(ts.packages(data, kind, "docker"))
    allowed: set[str] = set()
    for entry in data.get(kind, []):
        if entry.get("gap"):
            allowed.update(entry.get("packages", []))
    assert (native ^ docker) <= allowed, f"[[{kind}]] differs between modes: {sorted((native ^ docker) - allowed)}"


def test_mode_filter_is_exact(data):
    assert "bubblewrap" in ts.packages(data, "apt", "native")
    assert "bubblewrap" not in ts.packages(data, "apt", "docker")
    assert "x11vnc" in ts.packages(data, "apt", "docker")
    assert "x11vnc" not in ts.packages(data, "apt", "native")


def test_an_unknown_mode_is_refused():
    with pytest.raises(ValueError):
        ts.entry_modes({"modes": ["vm"]})


def test_resolve_takes_the_first_name_with_a_candidate():
    have = {"libasound2"}
    assert ts.resolve("libasound2t64|libasound2", check=have.__contains__) == "libasound2"
    assert ts.resolve("nothing|none", check=have.__contains__) is None


def test_the_cli_prints_lists(capsys):
    assert ts.main(["--file", str(TOOLSET), "apt", "--mode", "native"]) == 0
    out = capsys.readouterr().out.split()
    assert "ffmpeg" in out and "bubblewrap" in out
    assert ts.main(["--file", str(TOOLSET), "pin", "playwright_mcp"]) == 0
    assert capsys.readouterr().out.strip() == "0.0.85"
    assert ts.main(["--file", str(TOOLSET), "pin", "nope"]) == 1


# ------------------------------------------------------------------- pins


def test_list_pins_match_the_pins_table(data):
    pins = data["pins"]
    uv_tools = ts.packages(data, "uv_tool")
    assert _pinned(uv_tools, "playwright") == pins["playwright"]
    npm = ts.packages(data, "npm")
    assert f"@playwright/mcp@{pins['playwright_mcp']}" in npm


def test_pins_match_the_docker_images(data):
    pins = data["pins"]
    base = _dockerfile_args(DOCKERFILE)
    browser = _dockerfile_args(DOCKERFILE_BROWSER)
    assert base["UV_VERSION"] == pins["uv"]
    assert base["PYTHON_VERSION"] == pins["python"]
    assert browser["PLAYWRIGHT_VERSION"] == pins["playwright"]
    assert browser["PLAYWRIGHT_MCP_VERSION"] == pins["playwright_mcp"]
    assert browser["NODE_MAJOR"] == pins["node_major"]


def test_document_library_pins_match_the_docker_image(data):
    """The nine pinned document libraries of the base image (ARG DOC_*)."""
    pip = ts.packages(data, "pip")
    args = _dockerfile_args(DOCKERFILE)
    names = {
        "DOC_OPENPYXL": "openpyxl",
        "DOC_PYTHON_DOCX": "python-docx",
        "DOC_PYTHON_PPTX": "python-pptx",
        "DOC_PYPDF": "pypdf",
        "DOC_REPORTLAB": "reportlab",
        "DOC_WEASYPRINT": "weasyprint",
        "DOC_PILLOW": "pillow",
        "DOC_MARKDOWN": "markdown",
        "DOC_PANDAS": "pandas",
    }
    for arg, dist in names.items():
        if arg in args:
            assert _pinned(pip, dist) == args[arg], f"{dist}: list != Dockerfile {arg}"


def test_the_local_browser_uses_the_pinned_mcp(data):
    from chuk_agents_host.local_browser import PLAYWRIGHT_MCP_VERSION

    assert PLAYWRIGHT_MCP_VERSION == data["pins"]["playwright_mcp"]


# ------------------------------------------------- what the images really have


def test_the_docker_images_have_nothing_the_list_lacks(data):
    """Every apt package in the Dockerfiles is in the docker list. So the
    image cannot grow a tool that a native install does not get."""
    listed = _alternatives(ts.packages(data, "apt", "docker")) | _provided(data)
    in_images = _dockerfile_apt(DOCKERFILE) | _dockerfile_apt(DOCKERFILE_BROWSER)
    assert in_images, "could not read the apt lines of the Dockerfiles"
    extra = sorted(in_images - listed)
    assert not extra, f"in the Dockerfiles but not in agents/toolset.toml: {extra}"


@pytest.mark.xfail(reason="CHAT-283 builds the images from agents/toolset.toml", strict=False)
def test_the_docker_images_have_the_whole_list(data):
    listed = {n.split("|")[0] for n in ts.packages(data, "apt", "docker")}
    in_images = _dockerfile_apt(DOCKERFILE) | _dockerfile_apt(DOCKERFILE_BROWSER)
    assert listed <= in_images


@pytest.mark.skipif(not BOX_CLOUD_INIT.is_file(), reason="api_server checkout not next to this one")
def test_the_cloud_box_has_nothing_the_list_lacks(data):
    """The box's TOOL_PACKAGES (api_server) are a subset of the native list."""
    tree = ast.parse(BOX_CLOUD_INIT.read_text(encoding="utf-8"))
    box: list[str] = []
    for node in tree.body:
        if isinstance(node, ast.Assign) and any(
            isinstance(t, ast.Name) and t.id == "TOOL_PACKAGES" for t in node.targets
        ):
            box = ast.literal_eval(node.value)
    assert box, "TOOL_PACKAGES not found"
    listed = _alternatives(ts.packages(data, "apt", "native")) | _provided(data)
    extra = sorted(set(box) - listed)
    assert not extra, f"on the box but not in agents/toolset.toml: {extra}"
