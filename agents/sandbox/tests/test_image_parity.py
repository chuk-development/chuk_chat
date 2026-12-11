"""Tool parity of the built sandbox images (CHAT-283).

Runs ``scripts/agents_image_parity.py`` against the local images when Docker
is there, and skips otherwise:

* nothing in the committed baseline (agents/sandbox/docker/parity/) is missing
  from the image — a smaller image must not lose a tool;
* the image has the whole docker list of agents/toolset.toml (CHAT-282);
* the smoke test passes: shell, sudo, Python + documents, LibreOffice,
  ffmpeg, typst, pandoc, OCR, the skills dir, the CHAT-238 shell channel, and
  in the browser image Node, @playwright/mcp, Xvfb and a real Chromium
  screenshot.

Which images: ``AGENTS_PARITY_BASE_IMAGE`` / ``AGENTS_PARITY_BROWSER_IMAGE``,
else ``agents-base:latest`` / ``agents-browser:latest``. A default image whose
``dev.chuk.agents.toolset-version`` label is not the list's version is older
than the list and is skipped (build it again first).
"""

from __future__ import annotations

import importlib.util
import io
import os
import subprocess
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[3]
SCRIPT = REPO / "scripts" / "agents_image_parity.py"
PARITY_DIR = REPO / "agents" / "sandbox" / "docker" / "parity"

spec = importlib.util.spec_from_file_location("agents_image_parity", SCRIPT)
assert spec and spec.loader
parity = importlib.util.module_from_spec(spec)
spec.loader.exec_module(parity)

IMAGES = {
    "agents-base": ("AGENTS_PARITY_BASE_IMAGE", "agents-base:latest"),
    "agents-browser": ("AGENTS_PARITY_BROWSER_IMAGE", "agents-browser:latest"),
}

pytestmark = pytest.mark.skipif(not parity.docker_available(), reason="docker is not available")


def _image(name: str) -> str:
    env, default = IMAGES[name]
    image = os.environ.get(env) or default
    if not parity.image_present(image):
        pytest.skip(f"{image} is not built")
    if not os.environ.get(env):
        label = subprocess.run(
            ["docker", "image", "inspect", "-f",
             '{{ index .Config.Labels "dev.chuk.agents.toolset-version" }}', image],
            capture_output=True, text=True, timeout=30,
        ).stdout.strip()
        want = subprocess.run(
            ["python3", str(REPO / "scripts" / "agents-toolset.py"), "version"],
            capture_output=True, text=True, timeout=30,
        ).stdout.strip()
        if label != want:
            pytest.skip(f"{image} has toolset {label or 'none'}, the list is {want}: build it again")
    return image


@pytest.fixture(scope="module", params=sorted(IMAGES))
def built(request):
    image = _image(request.param)
    return request.param, image, parity.inventory(image)


def test_no_tool_of_the_baseline_is_missing(built):
    name, image, inv = built
    baseline = parity.load(str(PARITY_DIR / f"{name}.inventory"))
    out = io.StringIO()
    assert parity.report_diff(baseline, inv, out=out), out.getvalue()


def test_the_image_has_the_whole_toolset_list(built):
    _, image, inv = built
    out = io.StringIO()
    assert parity.toolset_check(image, inv=inv, out=out), out.getvalue()


def test_the_smoke_test_passes(built):
    _, image, _ = built
    out = io.StringIO()
    assert parity.smoke(image, out=out), out.getvalue()
