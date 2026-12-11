#!/usr/bin/env python3
"""Tool parity of the Agents sandbox images (CHAT-283).

The images ``agents-base`` and ``agents-browser`` (agents/sandbox/docker/)
were made smaller. Smaller must not mean "can do less". This script proves it
in two ways:

1. **Inventory diff.** It lists everything an agent run can use in an image:
   apt packages (and which are marked manual), Python distributions of the
   system ``python3``, ``uv tool`` installs, global npm packages, the
   Playwright browser directory, every executable on ``PATH``, and the image
   config (env, entrypoint, user, labels). Two images, or an image and a
   saved baseline, are then compared by NAME. Versions are listed too but do
   not count: a rebuild a week later gets newer Debian and Chrome patches.

2. **Smoke test.** It starts the image the way the sandbox does (bind-mounted
   workspace, uid remap, commands as the ``agents`` user) and runs real work:
   shell, sudo, python + the document stack (xlsx, docx, PDF via WeasyPrint),
   LibreOffice docx -> pdf, ffmpeg, qpdf, git, tmux, rg, uv, yt-dlp, typst and
   pandoc when present, the seeded skills in the workspace, the CHAT-238 shell
   channel; and in the browser image Node, @playwright/mcp, Xvfb, and a real
   Chromium launch through playwright-core with a screenshot.

Usage::

    scripts/agents_image_parity.py inventory IMAGE [-o FILE]
    scripts/agents_image_parity.py diff OLD NEW          # images or inventory files
    scripts/agents_image_parity.py check IMAGE BASELINE  # image vs saved baseline
    scripts/agents_image_parity.py smoke IMAGE
    scripts/agents_image_parity.py toolset IMAGE         # has all of agents/toolset.toml
    scripts/agents_image_parity.py all OLD NEW           # diff + toolset + smoke of NEW

Exit code 0 = parity, 1 = a tool missing or a failed smoke step. Items the
new image has in addition (the toolset list, CHAT-282) are listed, not failed.

Baselines live in agents/sandbox/docker/parity/<name>.inventory. Write a new
one only when the tool set changes on purpose:
``scripts/agents_image_parity.py inventory agents-base:latest -o agents/sandbox/docker/parity/agents-base.inventory``.

Stdlib only. Needs the ``docker`` CLI. Nothing is written outside
``<repo>/_scratch/image-parity/`` (the smoke workspace, removed at the end).
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import time
import uuid
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
SCRATCH = REPO / "_scratch" / "image-parity"
SEED_SKILLS = REPO / "agents" / "skills"
PARITY_DIR = REPO / "agents" / "sandbox" / "docker" / "parity"

#: Entries an older image may carry that the current one dropped on purpose.
#: Each one with the reason, so the list cannot grow silently.
INTENDED_REMOVALS = {
    # amd64 used to download Chrome for Testing next to Chrome stable and
    # point everything at Chrome stable. Nothing launched the second browser.
    "playwright:chromium-1255": "duplicate browser on amd64 (CHAT-283)",
}

#: What the in-container inventory prints. One "<category>\t<name>\t<detail>"
#: line per item; detail is informational (a version, a link target).
INVENTORY_SH = r"""
set -u
export LC_ALL=C
dpkg-query -W -f='${db:Status-Abbrev}\t${binary:Package}\t${Version}\n' 2>/dev/null \
  | awk -F'\t' '$1 ~ /^ii/ {print "dpkg\t" $2 "\t" $3}'
apt-mark showmanual 2>/dev/null | sed 's/^/apt-manual\t/; s/$/\t/'
if command -v python3 >/dev/null 2>&1; then
  python3 - <<'PY'
import importlib.metadata as m
seen = set()
for d in m.distributions():
    name = (d.metadata["Name"] or "").lower().replace("_", "-")
    if name and name not in seen:
        seen.add(name)
        print(f"pip\t{name}\t{d.version}")
PY
fi
if command -v uv >/dev/null 2>&1; then
  uv tool list 2>/dev/null | awk '/^[^- ]/ {print "uv-tool\t" $1 "\t" $2}'
fi
if command -v npm >/dev/null 2>&1; then
  root="$(npm root -g 2>/dev/null)"
  for p in "$root"/* "$root"/@*/*; do
    [ -f "$p/package.json" ] || continue
    case "$p" in */@\*) continue ;; esac
    name="${p#"$root"/}"
    ver="$(sed -n 's/^  "version": "\(.*\)",$/\1/p' "$p/package.json" | head -n1)"
    printf 'npm-global\t%s\t%s\n' "$name" "$ver"
  done
fi
if [ -d /opt/ms-playwright ]; then
  for d in /opt/ms-playwright/*; do
    [ -e "$d" ] && printf 'playwright\t%s\t\n' "${d##*/}"
  done
fi
IFS=:
for dir in $PATH; do
  [ -d "$dir" ] || continue
  for f in "$dir"/*; do
    [ -x "$f" ] && [ ! -d "$f" ] || continue
    printf 'bin\t%s\t%s\n' "$f" "$(readlink -f "$f" 2>/dev/null)"
  done
done
unset IFS
for f in /usr/local/lib/agents/* /etc/sudoers.d/* /opt/chromium-path; do
  [ -e "$f" ] && printf 'file\t%s\t\n' "$f"
done
[ -f /opt/chromium-path ] && printf 'chromium-path\t%s\t\n' "$(cat /opt/chromium-path)"
printf 'user\t%s\t\n' "$(getent passwd agents | cut -d: -f1,6,7)"
"""


# ------------------------------------------------------------------ helpers


def _run(argv: list[str], *, timeout: float = 600, check: bool = True, **kw) -> subprocess.CompletedProcess:
    proc = subprocess.run(argv, capture_output=True, text=True, timeout=timeout, **kw)
    if check and proc.returncode != 0:
        raise RuntimeError(f"{' '.join(argv[:4])} ... failed ({proc.returncode}): {proc.stderr.strip()[-800:]}")
    return proc


def docker_available() -> bool:
    if shutil.which("docker") is None:
        return False
    try:
        return _run(["docker", "info", "--format", "{{.ServerVersion}}"], timeout=20, check=False).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def image_present(image: str) -> bool:
    return _run(["docker", "image", "inspect", image], timeout=30, check=False).returncode == 0


def _config_lines(image: str) -> list[str]:
    raw = json.loads(_run(["docker", "image", "inspect", image]).stdout)[0]
    cfg = raw.get("Config") or {}
    lines = []
    for env in cfg.get("Env") or []:
        name, _, value = env.partition("=")
        lines.append(f"env\t{name}\t{value}")
    lines.append(f"config\tentrypoint\t{json.dumps(cfg.get('Entrypoint'))}")
    lines.append(f"config\tcmd\t{json.dumps(cfg.get('Cmd'))}")
    lines.append(f"config\tworkdir\t{cfg.get('WorkingDir') or ''}")
    lines.append(f"config\tuser\t{cfg.get('User') or ''}")
    for key, value in sorted((cfg.get("Labels") or {}).items()):
        lines.append(f"label\t{key}\t{value}")
    lines.append(f"config\tarch\t{raw.get('Architecture')}")
    return lines


def inventory(image: str) -> list[str]:
    """Sorted inventory lines of ``image`` (see :data:`INVENTORY_SH`)."""
    out = _run(
        ["docker", "run", "--rm", "--network", "none", "--entrypoint", "bash", image, "-c", INVENTORY_SH],
        timeout=300,
    ).stdout
    lines = [line for line in out.splitlines() if line.count("\t") >= 2]
    return sorted(set(lines + _config_lines(image)))


def load(source: str) -> list[str]:
    """An inventory file, or an image to inventory."""
    path = Path(source)
    if path.is_file():
        return [line for line in path.read_text().splitlines() if line and not line.startswith("#")]
    return inventory(source)


def _key(line: str) -> str:
    category, name, _ = line.split("\t", 2)
    if category == "env" and name in ("PLAYWRIGHT_MCP_VERSION",):
        return f"{category}:{name}"
    if category in ("env", "label", "config"):
        # The value IS the identity for config: a changed entrypoint or env
        # value is a behaviour change.
        return line.replace("\t", ":", 2)
    return f"{category}:{name}"


def diff(old: list[str], new: list[str]) -> tuple[list[str], list[str], list[str]]:
    """(missing in new, extra in new, version changes)."""
    old_map = {_key(line): line for line in old}
    new_map = {_key(line): line for line in new}
    missing = sorted(k for k in old_map if k not in new_map)
    extra = sorted(k for k in new_map if k not in old_map)
    changed = sorted(
        f"{k}: {old_map[k].split(chr(9), 2)[2]} -> {new_map[k].split(chr(9), 2)[2]}"
        for k in old_map.keys() & new_map.keys()
        if old_map[k] != new_map[k] and not k.startswith(("bin:",))
    )
    return missing, extra, changed


def report_diff(old: list[str], new: list[str], *, out=sys.stdout) -> bool:
    missing, extra, changed = diff(old, new)
    unexpected = [k for k in missing if k not in INTENDED_REMOVALS]
    print(f"items: old {len(old)}, new {len(new)}", file=out)
    print(f"missing in new: {len(missing)} ({len(missing) - len(unexpected)} intended)", file=out)
    for k in missing:
        why = INTENDED_REMOVALS.get(k)
        print(f"  - {k}" + (f"   [intended: {why}]" if why else ""), file=out)
    print(f"extra in new: {len(extra)}", file=out)
    for k in extra:
        print(f"  + {k}", file=out)
    print(f"version changes (informational): {len(changed)}", file=out)
    for line in changed[:200]:
        print(f"  ~ {line}", file=out)
    # Extra items are reported, not failed: since CHAT-282 an image grows by
    # the toolset list on purpose. What must never happen is a tool going away.
    ok = not unexpected
    print("PARITY OK" if ok else "PARITY FAILED", file=out)
    return ok


# ------------------------------------------------------------------ toolset

TOOLSET_PY = REPO / "scripts" / "agents-toolset.py"

#: Parts of the docker list that only the browser image carries.
BROWSER_ONLY_COMMANDS = ("node", "npm", "npx", "playwright-mcp")


def _toolset_lists() -> dict[str, list[str]]:
    def ts(*args: str) -> list[str]:
        return _run([sys.executable, str(TOOLSET_PY), *args]).stdout.split()

    return {
        "apt": ts("apt", "--mode", "docker"),
        "pip": ts("pip", "--mode", "docker"),
        "uv_tool": ts("uv-tools", "--mode", "docker"),
        "npm": ts("npm", "--mode", "docker"),
        "version": ts("version"),
    }


def _dist_name(spec: str) -> str:
    import re  # noqa: PLC0415

    return re.split(r"[\[=<>@ ]", spec, maxsplit=1)[0].lower().replace("_", "-")


def toolset_check(image: str, *, inv: list[str] | None = None, out=sys.stdout) -> bool:
    """Every entry of agents/toolset.toml (docker mode) is in ``image``.

    The browser image must have the whole list; the base image all of it but
    Node.js, the npm globals and the browser."""
    lists = _toolset_lists()
    inv = inv if inv is not None else load(image)
    have: dict[str, set[str]] = {}
    for line in inv:
        category, name, _ = line.split("\t", 2)
        have.setdefault(category, set()).add(name if category != "bin" else name.rsplit("/", 1)[-1])
    have_dpkg = {n.split(":", 1)[0] for n in have.get("dpkg", set())}
    is_browser = "AGENTS_BROWSER_VARIANT=1" in {
        f"{l.split(chr(9))[1]}={l.split(chr(9))[2]}" for l in inv if l.startswith("env\t")
    }
    missing: list[str] = []
    for name in lists["apt"]:
        if not any(alt in have_dpkg for alt in name.split("|")):
            missing.append(f"apt:{name}")
    for spec in lists["pip"]:
        if _dist_name(spec) not in have.get("pip", set()):
            missing.append(f"pip:{spec}")
    for spec in lists["uv_tool"]:
        if _dist_name(spec) not in have.get("uv-tool", set()):
            missing.append(f"uv-tool:{spec}")
    commands = ["typst", "pandoc", "python3", "uv", "yt-dlp", "gallery-dl", "markitdown", "playwright"]
    if is_browser:
        commands += list(BROWSER_ONLY_COMMANDS) + ["chromium"]
        for spec in lists["npm"]:
            if spec.rsplit("@", 1)[0] not in have.get("npm-global", set()):
                missing.append(f"npm:{spec}")
    for command in commands:
        if command not in have.get("bin", set()):
            missing.append(f"command:{command}")
    print(f"toolset {lists['version'][0]} ({'browser' if is_browser else 'base'} image {image}): "
          f"{len(lists['apt'])} apt, {len(lists['pip'])} pip, {len(lists['uv_tool'])} uv tools", file=out)
    for item in missing:
        print(f"  missing {item}", file=out)
    print("TOOLSET OK" if not missing else "TOOLSET INCOMPLETE", file=out)
    return not missing


# -------------------------------------------------------------------- smoke

#: (name, script, browser-only). Each runs as ``bash -c`` as the agent user in
#: /workspace and must exit 0.
SMOKE_STEPS: list[tuple[str, str, bool]] = [
    ("shell", 'test "$(whoami)" = agents && test "$(pwd)" = /workspace && echo ok', False),
    ("workspace write", "echo hi > /workspace/probe.txt && test -s /workspace/probe.txt", False),
    ("sudo", "sudo -n true", False),
    ("python", "python3 --version && python --version", False),
    ("document stack import", 'python3 -c "import openpyxl, docx, pptx, pypdf, reportlab, weasyprint, pandas, markdown, PIL"', False),
    ("xlsx + docx + pptx + pdf", r"""python3 - <<'PY'
import pandas as pd, docx, pptx, weasyprint, reportlab.pdfgen.canvas as c, pypdf, markdown
pd.DataFrame({"a": [1, 2]}).to_excel("/workspace/t.xlsx", index=False)
d = docx.Document(); d.add_paragraph("hello"); d.save("/workspace/t.docx")
pptx.Presentation().save("/workspace/t.pptx")
weasyprint.HTML(string=markdown.markdown("# Title\n\ntext")).write_pdf("/workspace/w.pdf")
cv = c.Canvas("/workspace/r.pdf"); cv.drawString(72, 72, "x"); cv.save()
assert len(pypdf.PdfReader("/workspace/w.pdf").pages) == 1
print("ok")
PY""", False),
    ("libreoffice docx->pdf", "cd /workspace && timeout 180 soffice --headless --convert-to pdf t.docx >/dev/null && head -c4 t.pdf | grep -q '%PDF'", False),
    ("qpdf", "qpdf --check /workspace/w.pdf >/dev/null", False),
    ("ffmpeg", "ffmpeg -v error -f lavfi -i testsrc=d=1:s=64x64 -pix_fmt yuv420p -y /workspace/t.mp4 && ffprobe -v error /workspace/t.mp4", False),
    ("git + git-lfs", "cd /workspace && git init -q g && git -C g lfs version >/dev/null && echo ok", False),
    ("tmux", "tmux -L parity new-session -d -s p 'sleep 30' && tmux -L parity has-session -t p && tmux -L parity kill-server", False),
    ("cli tools", "rg --version >/dev/null && jq --version && curl --version >/dev/null && wget --version >/dev/null && rsync --version >/dev/null && zip -v >/dev/null && unzip -v >/dev/null && file --version >/dev/null && ssh -V 2>/dev/null; true", False),
    ("uv + yt-dlp", "uv --version && uvx --version && yt-dlp --version", False),
    ("typst/pandoc when present", "for t in typst pandoc; do if command -v $t >/dev/null; then $t --version | head -n1; fi; done; true", False),
    ("toolset commands", "set -e; for c in 'typst --version' 'pandoc --version' 'gallery-dl --version' 'markitdown --help' 'tesseract --version' 'convert -version' 'gs --version' 'pdftk --version' 'sqlite3 --version' 'gcc --version' 'make --version' 'fdfind --version' 'exiftool -ver' 'sox --version' 'mediainfo --version' 'dot -V' 'pdftotext -v' 'espeak-ng --version' '/usr/bin/python3 -m venv --help' 'pipx --version'; do $c >/dev/null 2>&1 || { echo \"failed: $c\" >&2; exit 1; }; done; echo ok", False),
    ("pdf -> text + ocr", "cd /workspace && pdftotext w.pdf - | grep -q Title && pdftoppm -r 100 -png -singlefile w.pdf page && tesseract page.png - 2>/dev/null | grep -qi title && printf '= Hello\\n' > t.typ && typst compile t.typ tt.pdf && head -c4 tt.pdf | grep -q '%PDF' && printf '# Hi\\n' | pandoc -f markdown -t html | grep -q '<h1' && markitdown t.docx | grep -q hello", False),
    ("skills dir", "ls /workspace/skills/*/SKILL.md >/dev/null && head -n1 \"$(ls /workspace/skills/*/SKILL.md | head -n1)\"", False),
    ("node + npm", "node --version && npm --version", True),
    ("playwright-mcp", "playwright-mcp --version", True),
    ("chromium binary", 'test "$(readlink -f /usr/local/bin/chromium)" = "$(readlink -f "$(cat /opt/chromium-path)")" && chromium --version', True),
    ("browser launch + screenshot", r"""cd /workspace && NODE_PATH="$(npm root -g)/@playwright/mcp/node_modules" node -e '
const { chromium } = require("playwright-core");
(async () => {
  const b = await chromium.launch({ executablePath: process.env.AGENTS_BROWSER_EXECUTABLE, args: ["--no-sandbox", "--disable-dev-shm-usage"] });
  const p = await b.newPage();
  await p.setContent("<h1 style=\"font-family:sans-serif\">parity</h1>");
  await p.screenshot({ path: "/workspace/shot.png" });
  console.log(await b.version());
  await b.close();
})().catch(e => { console.error(e); process.exit(1); });
' && test "$(head -c 8 shot.png | od -An -tx1 | tr -d ' \n')" = 89504e470d0a1a0a && test "$(stat -c %s shot.png)" -gt 1000""", True),
    ("xvfb + x11vnc + xdotool", "Xvfb :97 -screen 0 320x200x24 >/dev/null 2>&1 & pid=$!; for i in $(seq 50); do xdpyinfo -display :97 >/dev/null 2>&1 && break; sleep 0.1; done; xdpyinfo -display :97 >/dev/null && DISPLAY=:97 xdotool getdisplaygeometry && command -v x11vnc socat xauth >/dev/null; rc=$?; kill $pid; exit $rc", True),
    ("browser helpers", "test -x /usr/local/bin/agents-browser-mcp && test -x /usr/local/bin/agents-vnc-up && test -f /usr/local/lib/agents/browser-mcp-owner.py && test -f /usr/local/lib/agents/webgl-mesa.js", True),
]


def _shell_channel_step(container: str) -> str:
    """The CHAT-238 persistent channel: same server loop the sandbox uses."""
    sys.path.insert(0, str(REPO / "agents" / "sandbox" / "src"))
    from chuk_agents_sandbox.shell_channel import SERVER, ShellChannel  # noqa: PLC0415

    channel = ShellChannel(["docker", "exec", "-i", "-u", "agents", "-w", "/workspace", container, "bash", "-c", SERVER])
    channel.start()
    try:
        rc, out, err = channel.run('echo "$PARITY_SECRET"; echo err >&2; exit 3', env={"PARITY_SECRET": "s3"}, timeout=30)
        if (rc, out.strip(), err.strip()) != (3, b"s3", b"err"):
            raise RuntimeError(f"unexpected reply {(rc, out, err)!r}")
        rc, out, _ = channel.run("python3 -c 'print(6*7)'", timeout=30)
        if (rc, out.strip()) != (0, b"42"):
            raise RuntimeError(f"unexpected reply {(rc, out)!r}")
    finally:
        channel.close()
    return "ok"


def smoke(image: str, *, out=sys.stdout) -> bool:
    browser = _run(
        ["docker", "image", "inspect", "-f", "{{range .Config.Env}}{{println .}}{{end}}", image]
    ).stdout
    is_browser = "AGENTS_BROWSER_VARIANT=1" in browser
    SCRATCH.mkdir(parents=True, exist_ok=True)
    workspace = SCRATCH / f"ws-{uuid.uuid4().hex[:8]}"
    workspace.mkdir()
    if SEED_SKILLS.is_dir():
        for group in SEED_SKILLS.iterdir():
            if group.is_dir():
                shutil.copytree(group, workspace / "skills", dirs_exist_ok=True)
    name = f"image-parity-{uuid.uuid4().hex[:8]}"
    ok = True
    try:
        _run([
            "docker", "run", "-d", "--rm", "--name", name,
            "-e", f"AGENTS_UID={os.getuid()}", "-e", f"AGENTS_GID={os.getgid()}",
            "-v", f"{workspace}:/workspace", image,
        ], timeout=120)
        time.sleep(1)
        print(f"smoke {image} ({'browser' if is_browser else 'base'})", file=out)
        for label, script, browser_only in SMOKE_STEPS:
            if browser_only and not is_browser:
                continue
            proc = _run(
                ["docker", "exec", "-u", "agents", "-w", "/workspace", name, "bash", "-c", script],
                timeout=300, check=False,
            )
            detail = (proc.stdout.strip().splitlines() or [""])[-1][:90]
            if proc.returncode == 0:
                print(f"  ok    {label:28s} {detail}", file=out)
            else:
                ok = False
                print(f"  FAIL  {label:28s} rc={proc.returncode} {proc.stderr.strip()[-400:]}", file=out)
        try:
            print(f"  ok    {'shell channel (CHAT-238)':28s} {_shell_channel_step(name)}", file=out)
        except Exception as exc:  # noqa: BLE001
            ok = False
            print(f"  FAIL  {'shell channel (CHAT-238)':28s} {exc}", file=out)
    finally:
        subprocess.run(["docker", "rm", "-f", name], capture_output=True, timeout=60)
        shutil.rmtree(workspace, ignore_errors=True)
    print("SMOKE OK" if ok else "SMOKE FAILED", file=out)
    return ok


# ---------------------------------------------------------------------- cli


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = parser.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("inventory")
    p.add_argument("image")
    p.add_argument("-o", "--output")
    p = sub.add_parser("diff")
    p.add_argument("old")
    p.add_argument("new")
    p = sub.add_parser("check")
    p.add_argument("image")
    p.add_argument("baseline")
    p = sub.add_parser("smoke")
    p.add_argument("image")
    p = sub.add_parser("toolset")
    p.add_argument("image")
    p = sub.add_parser("all")
    p.add_argument("old")
    p.add_argument("new")
    args = parser.parse_args(argv)

    if not docker_available():
        print("docker is not available", file=sys.stderr)
        return 2
    if args.cmd == "inventory":
        lines = inventory(args.image)
        text = f"# inventory of {args.image} (scripts/agents_image_parity.py)\n" + "\n".join(lines) + "\n"
        if args.output:
            Path(args.output).write_text(text)
        else:
            sys.stdout.write(text)
        return 0
    if args.cmd in ("diff", "check"):
        old = load(args.old if args.cmd == "diff" else args.baseline)
        new = load(args.new if args.cmd == "diff" else args.image)
        return 0 if report_diff(old, new) else 1
    if args.cmd == "smoke":
        return 0 if smoke(args.image) else 1
    if args.cmd == "toolset":
        return 0 if toolset_check(args.image) else 1
    new = load(args.new)
    ok = report_diff(load(args.old), new)
    ok = toolset_check(args.new, inv=new) and ok
    ok = smoke(args.new) and ok
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
