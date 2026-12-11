"""CHAT-290: the host's system unit must not break the bwrap fence.

systemd's ``ProtectKernelTunables=`` (and ``ProtectProc=``/``ProcSubset=``)
put read-only or hidden mounts over parts of ``/proc``. A user namespace may
then not mount a fresh ``/proc``, so bwrap fails inside the service only
("Can't mount proc on /newroot/proc: Operation not permitted") while the
same command works in a shell. With ``AGENTS_LOCAL_ISOLATION=bwrap`` every
command is then refused (before CHAT-290 it ran with no fence at all).
"""

from __future__ import annotations

from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
UNITS = (REPO_ROOT / "scripts" / "chuk-agents-host.service",)
FORBIDDEN = ("ProtectKernelTunables=", "ProtectProc=", "ProcSubset=")


def _settings(path: Path) -> list[str]:
    return [
        line.strip()
        for line in path.read_text().splitlines()
        if line.strip() and not line.lstrip().startswith("#")
    ]


def test_host_unit_leaves_proc_mountable_for_bwrap():
    for unit in UNITS:
        settings = _settings(unit)
        assert any(s.startswith("ExecStart=") for s in settings), unit
        for setting in settings:
            assert not setting.startswith(FORBIDDEN), f"{unit.name}: {setting}"
