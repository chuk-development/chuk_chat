#!/usr/bin/env python3
"""Read agents/toolset.toml, the one toolset list of both install modes (CHAT-282).

Stdlib only (Python >= 3.11, for tomllib), so the native installer, a
Dockerfile build step and the tests can all call it.

    agents-toolset.py version
    agents-toolset.py pin NAME
    agents-toolset.py apt   [--mode native|docker] [--resolve]
    agents-toolset.py pip   [--mode ...]
    agents-toolset.py uv-tools [--mode ...]
    agents-toolset.py npm   [--mode ...]
    agents-toolset.py gaps
    agents-toolset.py json

``apt`` prints one name per line. An entry "a|b" is printed as is, unless
``--resolve`` is given: then the first name with an install candidate
(``apt-cache policy``) is printed, and a name with no candidate is an error.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

try:
    import tomllib
except ModuleNotFoundError:  # pragma: no cover - Python < 3.11
    sys.stderr.write("agents-toolset.py needs Python 3.11 or newer (tomllib)\n")
    raise SystemExit(2)

MODES = ("native", "docker")
LIST_KINDS = ("apt", "pip", "uv_tool", "npm")
DEFAULT_PATH = Path(__file__).resolve().parent.parent / "agents" / "toolset.toml"


def load(path: Path = DEFAULT_PATH) -> dict:
    with path.open("rb") as fh:
        data = tomllib.load(fh)
    if data.get("schema") != 1:
        raise ValueError(f"{path}: unknown schema {data.get('schema')!r}")
    return data


def entry_modes(entry: dict) -> tuple[str, ...]:
    modes = tuple(entry.get("modes") or MODES)
    for mode in modes:
        if mode not in MODES:
            raise ValueError(f"unknown mode {mode!r} in {entry}")
    return modes


def packages(data: dict, kind: str, mode: str | None = None) -> list[str]:
    """The packages of one kind, in file order, without duplicates."""
    out: list[str] = []
    for entry in data.get(kind, []):
        if mode is not None and mode not in entry_modes(entry):
            continue
        for name in entry.get("packages", []):
            if name not in out:
                out.append(name)
    return out


def gaps(data: dict) -> list[dict]:
    """Every entry that is in one mode only, with its gap id."""
    out = []
    for kind in ("apt", "binary", "runtime", "pip", "uv_tool", "npm", "browser"):
        for entry in data.get(kind, []):
            modes = entry_modes(entry)
            if set(modes) != set(MODES):
                out.append(
                    {
                        "kind": kind,
                        "group": entry.get("group") or entry.get("name") or "",
                        "modes": list(modes),
                        "gap": entry.get("gap") or "",
                    }
                )
    return out


def has_candidate(name: str) -> bool:
    try:
        done = subprocess.run(
            ["apt-cache", "policy", name], capture_output=True, text=True, timeout=60
        )
    except (OSError, subprocess.SubprocessError):
        return False
    for line in done.stdout.splitlines():
        line = line.strip()
        if line.startswith("Candidate:"):
            return line.split(":", 1)[1].strip() not in ("", "(none)")
    return False


def resolve(name: str, check=has_candidate) -> str | None:
    for alt in name.split("|"):
        alt = alt.strip()
        if alt and check(alt):
            return alt
    return None


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="agents-toolset.py", description=__doc__.splitlines()[0])
    parser.add_argument("--file", type=Path, default=DEFAULT_PATH)
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("version")
    pin = sub.add_parser("pin")
    pin.add_argument("name")
    for name in ("apt", "pip", "uv-tools", "npm"):
        p = sub.add_parser(name)
        p.add_argument("--mode", choices=MODES)
        if name == "apt":
            p.add_argument("--resolve", action="store_true")
    sub.add_parser("gaps")
    sub.add_parser("json")
    args = parser.parse_args(argv)

    data = load(args.file)
    if args.cmd == "version":
        print(data["version"])
        return 0
    if args.cmd == "pin":
        value = data.get("pins", {}).get(args.name)
        if value is None:
            sys.stderr.write(f"no pin {args.name!r}\n")
            return 1
        print(value)
        return 0
    if args.cmd == "gaps":
        for gap in gaps(data):
            print(f"{gap['kind']}\t{gap['group']}\t{','.join(gap['modes'])}\t{gap['gap']}")
        return 0
    if args.cmd == "json":
        json.dump(data, sys.stdout, indent=2, sort_keys=True)
        print()
        return 0
    kind = {"uv-tools": "uv_tool"}.get(args.cmd, args.cmd)
    names = packages(data, kind, args.mode)
    if kind == "apt" and args.resolve:
        missing = []
        resolved = []
        for name in names:
            got = resolve(name)
            if got is None:
                missing.append(name)
            else:
                resolved.append(got)
        if missing:
            sys.stderr.write("no install candidate: " + " ".join(missing) + "\n")
            return 1
        names = resolved
    for name in names:
        print(name)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
