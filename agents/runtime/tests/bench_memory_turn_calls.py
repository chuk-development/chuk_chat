"""CHAT-249 (audit item 21): background memory model calls per 100 turns.

After each interactive turn the runtime may start two background model calls:
the backend's turn extraction (Hindsight retain / Mem0 add) and the quoted
user-note extraction (only for a prompt of ``EXTRACT_MIN_CHARS`` or more).
This counts both, before and after :func:`turn_memory_plan`, over

* ``--db PATH``: the interactive runs of a state db, read-only. Only the
  structure is read (prompt length, names of the tools that ran); no text is
  printed or kept;
* without ``--db``: nothing (say where the turns come from).

  agents/runtime/.venv/bin/python agents/runtime/tests/bench_memory_turn_calls.py \\
      --db ~/.local/share/chuk-agents/executor-state.db
"""

from __future__ import annotations

import argparse
import json
import sqlite3
from pathlib import Path

from chuk_agents_runtime.runtime import _is_resend, turn_memory_plan

#: The CHAT-179 note-extraction gate. CHAT-279 removed that extraction; the
#: bench keeps the number to compare old runs.
EXTRACT_MIN_CHARS = 12


def turns_from_db(path: str) -> list[tuple[int, int, tuple[str, ...], bool]]:
    """``(prompt chars, answer chars, tool names, resend)`` of every
    interactive run. The texts are compared in memory, never kept."""
    uri = Path(path).expanduser().resolve().as_uri() + "?mode=ro"
    con = sqlite3.connect(uri, uri=True)
    try:
        runs = con.execute(
            "SELECT session_id, first_mid, last_mid, length(trim(prompt)), "
            "length(coalesce(final_answer, '')), prompt FROM runs "
            "WHERE origin IS NULL OR origin = 'app'"
        ).fetchall()
        out = []
        for session_id, first, last, plen, alen, prompt in runs:
            names: tuple[str, ...] = ()
            resend = False
            if first is not None and last is not None:
                names = tuple(
                    n
                    for (n,) in con.execute(
                        "SELECT json_extract(content, '$.name') FROM messages "
                        "WHERE session_id = ? AND id BETWEEN ? AND ? AND role = 'tool'",
                        (session_id, first, last),
                    )
                    if n
                )
                rows = []
                for role, content in con.execute(
                    "SELECT role, content FROM messages WHERE session_id = ? AND id <= ? "
                    "AND role = 'user' ORDER BY id DESC LIMIT 40",
                    (session_id, last),
                ):
                    try:
                        rows.append({"role": role, "content": json.loads(content)})
                    except ValueError:
                        continue
                resend = _is_resend(list(reversed(rows)), prompt)
            out.append((int(plen or 0), int(alen or 0), names, resend))
        return out
    finally:
        con.close()


def count(turns) -> dict:
    before = after = 0
    reasons: dict[str, int] = {}
    for plen, alen, names, resend in turns:
        prompt = "x" * plen  # only the length matters to the plan
        notes_gate = plen >= EXTRACT_MIN_CHARS
        before += (1 if (plen or alen) else 0) + (1 if notes_gate else 0)
        plan = turn_memory_plan(prompt, names, resend=False)
        if plan.retain or plan.notes:
            plan = turn_memory_plan(prompt, names, resend=resend) if resend else plan
        reasons[plan.reason] = reasons.get(plan.reason, 0) + 1
        after += (1 if plan.retain and (plen or alen) else 0) + (1 if plan.notes and notes_gate else 0)
    n = max(1, len(turns))
    return {
        "turns": len(turns),
        "calls_before": before,
        "calls_after": after,
        "per_100_turns_before": round(before * 100 / n, 1),
        "per_100_turns_after": round(after * 100 / n, 1),
        "saved_pct": round(100 * (before - after) / max(1, before), 1),
        "plan_reasons": reasons,
    }


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--db", required=True)
    args = ap.parse_args()
    print(json.dumps(count(turns_from_db(args.db))))


if __name__ == "__main__":
    main()
