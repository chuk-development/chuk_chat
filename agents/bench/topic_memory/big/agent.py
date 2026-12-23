"""The AI in its loop, and the grade of its answer."""

from __future__ import annotations

import json
import time
from pathlib import Path
from typing import Any

from ..match import matches
from ..memories import Line
from .arms import Arms, Session
from .build import Built, Finder, plain
from .data import Question
from .melious import CallFailed

LIMIT = 8
#: A result that names more topics than this is a list of all places. It does
#: not show the right one.
MANY_TOPICS = 40
PROMPTS = Path(__file__).parent / "prompts"
_FORM = "\n\nAnswer with one JSON object in this form and nothing else:\n"


def prompt(name: str) -> str:
    return (PROMPTS / f"{name}.md").read_text(encoding="utf-8").strip()


def system_prompt(session: Session, today: str) -> str:
    return prompt("agent").replace("{date}", today).replace("{limit}", str(LIMIT)) + "\n\n" + session.system


def run_loop(client: Any, session: Session, question: str, today: str, salt: str = "") -> dict[str, Any]:
    """The AI searches as often as it wants, at most ``LIMIT`` times, and
    answers. The numbers are those of the real calls, also from the cache."""
    recall = session.recall(question)
    messages: list[dict] = [
        {"role": "system", "content": system_prompt(session, today)}, *recall, {"role": "user", "content": question},
    ]
    shown = [m["content"] for m in recall]
    out: dict[str, Any] = {
        "calls": [], "model_calls": 0, "in": 0, "out": 0, "model_seconds": 0.0, "tool_seconds": 0.0, "limit_hit": False, "model": "",
    }
    while True:
        full = len(out["calls"]) >= LIMIT
        body = {"messages": messages, "tools": session.tools, "tool_choice": "none" if full else "auto", "temperature": None}
        answer = client.ask(body, salt)
        out["model_calls"] += 1
        out["in"] += answer["in"]
        out["out"] += answer["out"]
        out["model_seconds"] += answer["seconds"]
        out["model"] = answer["model"] or out["model"]
        message = answer["message"]
        calls = [] if full else message.get("tool_calls") or []
        if not calls:
            out["answer"] = (message.get("content") or "").strip()
            out["limit_hit"] = full
            if not out["answer"]:
                raise CallFailed("the model gave no answer")
            break
        messages.append({"role": "assistant", "content": message.get("content") or "", "tool_calls": calls})
        for call in calls:
            name = str((call.get("function") or {}).get("name") or "")
            try:
                args = json.loads((call.get("function") or {}).get("arguments") or "{}")
            except ValueError:
                args = None
            if len(out["calls"]) >= LIMIT:
                text = '{"ok": false, "error": "no tool calls are left: answer now"}'
            elif not isinstance(args, dict):
                out["calls"].append({"tool": name, "args": {}, "bad": True})
                text = '{"ok": false, "error": "the arguments are not JSON"}'
            else:
                text, seconds = session.dispatch(name, args)
                out["tool_seconds"] += seconds
                out["calls"].append({"tool": name, "args": args, "chars": len(text)})
                shown.append(text)
            messages.append({"role": "tool", "tool_call_id": call.get("id") or "", "name": name, "content": text})
    out["shown"] = shown
    return out


# -- was the right place shown? ------------------------------------------------------------


def look(q: Question, finder: Finder, run: dict[str, Any], topics: set[str]) -> dict[str, Any]:
    """For each needed thing: is it stored, was its place shown or opened, was
    the line itself seen? ``topics`` are the paths without ``.md``."""
    said = [plain(t) for t in run["shown"]]
    named: set[str] = set()
    for text in run["shown"]:
        found = {t for t in topics if t in text}
        if len(found) <= MANY_TOPICS and '"files": [' not in text[:40]:
            named |= found
    for call in run["calls"]:
        path = str(call["args"].get("path") or "").removesuffix(".md").strip("/")
        if path in topics:
            named.add(path)
    stored, place, seen = [], [], []
    for gold in q.gold:
        lines: list[Line] = finder.lines(gold)
        stored.append(bool(lines))
        # A long line can be cut in the note in front of the question.
        hit = any(plain(x.text)[:240] in t for x in lines for t in said)
        seen.append(hit)
        place.append(hit or any(x.path and x.path.removesuffix(".md") in named for x in lines))
    return {"stored": stored, "place": place, "seen": seen}


# -- was the answer right? --------------------------------------------------------------------


def _ask_json(client: Any, name: str, data: dict, form: str) -> dict:
    for salt in ("", "again"):
        found, _ = client.json(prompt(name) + _FORM + form, json.dumps(data, ensure_ascii=False), salt)
        if found is not None:
            return found
    raise CallFailed(f"{name}: no JSON")


def judge(client: Any, q: Question, answer: str) -> bool:
    reference = q.answer + (" (this was the value before the last change)" if q.kind == "before" else "")
    out = _ask_json(
        client, "judge_unknown" if q.grade == "unknown" else "judge",
        {"question": q.q, "reference": reference, "answer": answer}, '{"reason": "...", "correct": true or false}')
    return out.get("correct") is True


def grade(client: Any, q: Question, answer: str) -> tuple[bool, str]:
    """Code first: the value stands in the answer and no old value does. All
    else goes to the judge."""
    if q.grade == "match" and matches(q.match, answer):
        return True, "code"
    return judge(client, q, answer), "judge"


def holds(client: Any, q: Question, lines: list[str]) -> bool:
    if not lines:
        return False
    data = {"question": q.q, "right_answer": q.answer, "lines": lines}
    return _ask_json(client, "holds", data, '{"evidence": ["..."], "holds": true or false}').get("holds") is True


NOT_STORED, NOT_FOUND, READ_WRONG, INVENTED = "not stored", "not found", "read wrong", "invented"


def reason(client: Any, q: Question, arm: str, finder: Finder, run: dict[str, Any], seen: dict[str, Any]) -> str:
    """Why the answer is wrong. For our own memories the code knows it. In
    LoCoMo a turn gives several facts, so a model reads the lines."""
    if q.grade == "unknown":
        return INVENTED
    if q.gold and not q.gold[0].turn:
        if not all(seen["stored"]):
            return NOT_STORED
        return READ_WRONG if all(seen["seen"]) else NOT_FOUND
    if holds(client, q, [t[:24_000] for t in run["shown"]]):
        return READ_WRONG
    near = {x.id: x for g in q.gold for x in finder.lines(g)}
    sources = {f"note-{g.source}" for g in q.gold}
    for x in finder.rows:  # All that the same chats taught.
        if x.source in sources:
            near.setdefault(x.id, x)
    if arm == "embed":  # This memory does not know its sources.
        words = {w for g in q.gold for w in plain(g.turn).split() if len(w) > 4}
        ranked = sorted(finder.rows, key=lambda x: -len(words & set(plain(x.text).split())))
        near |= {x.id: x for x in ranked[:40]}
    rows = [f"{x.text} ({x.date})" for x in list(near.values())[:150]]
    return NOT_FOUND if holds(client, q, rows) else NOT_STORED


def answer_one(client: Any, arms: Arms, arm: str, q: Question, topics: set[str], repeat: int) -> dict[str, Any]:
    """One question with one arm: the whole record of the result file."""
    built: Built = arms.built
    failures = arms.embedder.failures
    session = arms.session(arm)
    try:
        run = run_loop(client, session, q.q, built.corpus.today, f"r{repeat}" if repeat else "")
    finally:
        session.close()
    finder = arms.finders[arm]
    seen = look(q, finder, run, topics)
    ok, by = grade(client, q, run["answer"])
    row = {
        "corpus": built.corpus.name, "arm": arm, "id": q.id, "kind": q.kind, "lang": q.lang, "via": q.via, "repeat": repeat,
        "q": q.q, "reference": q.answer, "answer": run["answer"], "ok": ok, "by": by,
        "reason": "" if ok else reason(client, q, arm, finder, run, seen),
        **seen, **{k: run[k] for k in ("calls", "model_calls", "in", "out", "limit_hit", "model")},
        "model_seconds": round(run["model_seconds"], 2), "tool_seconds": round(run["tool_seconds"], 3),
        "need": [g.text for g in q.gold],
    }
    if arm == "engine" and not repeat and q.gold:
        # The old measure: the place of the needed line in one plain search.
        facts = built.service.recall(built.workspace, q.q, limit=8, timeout=30.0)
        row["ranks"] = []
        for gold in q.gold:
            wanted = {x.id for x in finder.lines(gold)}
            row["ranks"].append(next((n for n, f in enumerate(facts, 1) if f.id in wanted), 0))
    if arms.embedder.failures != failures:
        # The engine hides a lost vector and searches with words alone.
        raise CallFailed("an embedding failed during the question")
    row["at"] = time.strftime("%Y-%m-%dT%H:%M:%S")
    return row
