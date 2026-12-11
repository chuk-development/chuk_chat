"""``agents-host update ...`` (CHAT-263, docs/agents/HOST_UPDATES.md).

- ``status [--json]`` — the version ``current`` points at, the trial, the
  last result, the policy. What api_server's cloud rollout reads.
- ``poke`` — "a newer signed release may exist": the running host checks
  within a minute and updates by itself when no task runs. Carries nothing.
- ``apply`` — check, verify, install and switch now, with no idle wait. For
  a host that is NOT running (a pool box, a stopped service). The switch
  takes effect at the next start, which runs the health check.
- ``policy auto|ask`` — on a user's computer: update by itself when idle, or
  only after "Install" in the app.
- ``rollback`` — ``current`` back to the previous release (manual).
"""

from __future__ import annotations

import argparse
import json
from typing import Any, Callable

from .installer import Installer, detect_running
from .release import ReleaseError, parse_manifest


def add_parser(sub) -> None:
    p = sub.add_parser(
        "update",
        help="signed automatic updates of this host (status, poke, apply, policy)",
        description="Signed automatic updates (docs/agents/HOST_UPDATES.md).",
    )
    p.add_argument("--workspace", default=None, help=argparse.SUPPRESS)
    us = p.add_subparsers(dest="update_command")
    st = us.add_parser("status", help="installed version, trial, last result")
    st.add_argument("--json", action="store_true")
    us.add_parser("poke", help="ask the running host to check for a release now")
    us.add_parser("apply", help="install the newest signed release now (host not running)")
    pol = us.add_parser("policy", help="auto (default) or ask")
    pol.add_argument("policy", choices=("auto", "ask"))
    us.add_parser("rollback", help="go back to the previous release")
    us.add_parser("reset-failures", help="try versions again that failed twice")


def _installed_version(installer: Installer) -> tuple[str, str]:
    target = installer.current_target()
    if target is None:
        return "0.0.0", ""
    try:
        m = parse_manifest((target / "release.json").read_bytes())
        return str(m.version), m.git_sha
    except (OSError, ReleaseError):
        return "0.0.0", ""


def status_dict(installer: Installer) -> dict:
    version, sha = _installed_version(installer)
    state: dict = {}
    try:
        loaded = json.loads((installer.layout.update_dir / "state.json").read_text(encoding="utf-8"))
        if isinstance(loaded, dict):
            state = loaded
    except (OSError, ValueError):
        pass
    return {
        "installed": version,
        "git_sha": sha,
        "trial": installer.trial(),
        "policy": state.get("policy", "auto"),
        "latest": state.get("latest"),
        "last_result": state.get("last_result"),
        "last_check": state.get("last_check"),
        "max_installed": state.get("max_installed"),
        "failures": state.get("failures") or {},
    }


def cmd_update(args: argparse.Namespace, *, out: Callable[..., Any] = print, module_file: str | None = None) -> int:
    running = detect_running(module_file or __file__)
    if running.layout is None:
        out("updates are off: this host runs from a developer checkout")
        return 2
    installer = Installer(running.layout, log=lambda m: out(m))
    command = getattr(args, "update_command", None) or "status"
    upd = running.layout.update_dir
    if command == "status":
        info = status_dict(installer)
        if getattr(args, "json", False):
            out(json.dumps(info, sort_keys=True))
        else:
            for key in ("installed", "max_installed", "git_sha", "trial", "policy", "latest", "failures", "last_result"):
                out(f"{key:12} {info.get(key)}")
        return 0
    if command == "poke":
        upd.mkdir(parents=True, exist_ok=True)
        (upd / "poke").write_text("", encoding="utf-8")
        out("the running host checks for a signed release within a minute")
        return 0
    if command == "rollback":
        if installer.rollback():
            out("rolled back; restart the host service")
            return 0
        out("no previous release to go back to")
        return 1
    if command == "reset-failures":
        from .service import HostUpdateService
        from .source import GitHubReleaseSource

        svc = HostUpdateService(
            running=running, installer=installer, source=GitHubReleaseSource(),
            is_idle=lambda: True, relay_state=lambda: None, health_probe=lambda: (True, ""),
            request_restart=lambda _f: None, can_restart=False, log=out,
        )
        svc.reset_failures()
        out("failure counts cleared")
        return 0
    if command == "policy":
        from .service import HostUpdateService
        from .source import GitHubReleaseSource

        svc = HostUpdateService(
            running=running, installer=installer, source=GitHubReleaseSource(),
            is_idle=lambda: True, relay_state=lambda: None, health_probe=lambda: (True, ""),
            request_restart=lambda _f: None, can_restart=False, log=out,
        )
        frame = svc.handle_frame({"type": "host_update", "action": "policy", "policy": args.policy})
        if frame.get("error"):
            out(frame["error"])
            return 1
        out(f"policy: {frame['policy']}")
        return 0
    if command == "apply":
        from .service import HostUpdateService
        from .source import GitHubReleaseSource

        def switch_now(fn):
            if fn is not None:
                fn()

        svc = HostUpdateService(
            running=running, installer=installer, source=GitHubReleaseSource(),
            is_idle=lambda: True, relay_state=lambda: None, health_probe=lambda: (True, ""),
            request_restart=switch_now, can_restart=True, log=out,
        )
        state = svc.apply_now()
        out(f"update: {state} {svc.status_frame().get('detail', '')}".rstrip())
        if state == "restarting":
            out("switched; the next start of the host runs the new release")
            return 0
        return 0 if state in ("up_to_date",) else 1
    out(f"unknown update command {command!r}")
    return 2
