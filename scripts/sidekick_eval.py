"""Research eval of the Sidekick, outside the app (CHAT-302).

Runs real tasks through a real Executor (the host's code, this checkout),
the account's real model route through api.chuk.chat and the host-side
Playwright browser. Each task runs in a fresh scratch session. The eval has
an account session of its own (minted once like the host's), so it never
rotates the host's or the app's login. Results go to ``_scratch/sidekick_eval/<stamp>/<task>.json``.

  agents/host/.venv/bin/python scripts/sidekick_eval.py [TASK_ID ...] \
      [--model deepseek/deepseek-v4.1-flash-1017] [--provider ionstream/flex] \
      [--effort low] [--timeout 900] [--label NAME]

Tasks live in ``scripts/sidekick_eval_tasks.json``. With no TASK_ID every
task runs, one after the other.
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import threading
import time
import uuid
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
OUT_ROOT = REPO / "_scratch" / "sidekick_eval"
#: One state dir for every eval run, so the debug UI shows them all:
#:   agents/host/.venv/bin/agents-host debug --port 8792 --workspace _scratch/sidekick_eval/home
EVAL_HOME = OUT_ROOT / "home"
EVAL_HOME.mkdir(parents=True, exist_ok=True)
# Before the runtime is imported: the tracer reads these once.
os.environ.setdefault("AGENTS_TRACE", "1")
os.environ.setdefault("AGENTS_TRACE_CONTENT", "1")
os.environ.setdefault("AGENTS_TRACE_DIR", str(EVAL_HOME / "trace"))
sys.path.insert(0, str(REPO / "agents/executor/tests"))
sys.path.insert(0, str(REPO / "agents/host/src"))
from wiring import paired_channel  # noqa: E402

from chuk_agents_executor import ControllerSession, Executor, loopback_pair  # noqa: E402
from chuk_agents_executor.backend import make_backend_model_select  # noqa: E402
from chuk_agents_executor.protocol import task_payload  # noqa: E402
from chuk_agents_runtime.backend import SupabaseSession, fetch_models_info  # noqa: E402
from chuk_agents_sandbox import LocalEnvironment  # noqa: E402

STATE = Path.home() / ".local/share/chuk-agents"
TASKS = Path(__file__).with_name("sidekick_eval_tasks.json")


EVAL_SESSION = EVAL_HOME / "eval_session.json"


def _save_eval_session(sess: SupabaseSession) -> None:
    data = {"access_token": sess.access_token, "refresh_token": sess.refresh_token,
            "supabase_url": sess.supabase_url, "anon_key": sess.anon_key,
            "expires_at": sess.expires_at}
    EVAL_SESSION.write_text(json.dumps(data))
    EVAL_SESSION.chmod(0o600)


def account() -> SupabaseSession:
    """A session of the eval's own (CHAT-302), so the eval never spends the
    host's or the app's refresh token. Minted once through the API route the
    app uses for the host (``POST /v2/agents/host-session``, with the host's
    still valid access token), then refreshed on its own and saved back."""
    if not EVAL_SESSION.exists():
        from chuk_agents_host.account_store import AccountStore
        import httpx

        t = AccountStore(STATE / "account.json").token() or {}
        assert t.get("expires_at", 0) > time.time() + 60, (
            "no eval session yet and the host token is expired: open the app once, then retry")
        r = httpx.post("https://api.chuk.chat/v2/agents/host-session",
                       headers={"Authorization": f"Bearer {t['access_token']}"}, timeout=30)
        r.raise_for_status()
        j = r.json()
        sess = SupabaseSession(access_token=j["access_token"], refresh_token=j["refresh_token"],
                               supabase_url=t["supabase_url"], anon_key=t["anon_key"],
                               expires_at=float(j.get("expires_at") or time.time() + 3000))
        _save_eval_session(sess)
    d = json.loads(EVAL_SESSION.read_text())
    sess = SupabaseSession(access_token=d["access_token"], refresh_token=d["refresh_token"],
                           supabase_url=d["supabase_url"], anon_key=d["anon_key"],
                           expires_at=d.get("expires_at"))
    sess.on_self_refreshed = _save_eval_session
    if sess.is_expired(skew=300):
        sess.refresh()
        _save_eval_session(sess)
    return sess


def short(value, limit=600):
    text = value if isinstance(value, str) else json.dumps(value, ensure_ascii=False, default=str)
    return text if len(text) <= limit else text[:limit] + f"... [{len(text)} chars]"


def run_task(task: dict, args, select, session, out_dir: Path) -> dict:
    from chuk_agents_host.local_browser import local_browser_mcp_entry

    from chuk_agents_host.seed_skills import seed_workspace_skills

    work = out_dir / "work" / task["id"]
    (work / "ws").mkdir(parents=True, exist_ok=True)
    # The shipped skills, as the host seeds them into an agent workspace.
    seed_workspace_skills(str(work / "ws"))
    channel = paired_channel()
    c_ep, e_ep = loopback_pair()
    model = args.model
    ex = Executor(
        name="sidekick-eval",
        endpoint=e_ep,
        opener=channel.executor.opener,
        sealer=channel.executor.sealer,
        environment=LocalEnvironment(workdir=str(work / "ws")),
        db_path=str(EVAL_HOME / "executor-state.db"),
        workspace=str(work / "ws"),
        model_factory=lambda: select(model, args.provider, args.effort),
        model_select=select,
        account_token_provider=lambda: session.access_token,
        account_session_provider=lambda: session,
        local_browser_mcp=None if args.no_browser else local_browser_mcp_entry(),
        run_max_seconds=float(args.timeout),
    )
    ctl = ControllerSession(endpoint=c_ep, sealer=channel.controller.sealer,
                            opener=channel.controller.opener)
    key = f"local:eval-{task['id']}-{args.label or 'run'}:{uuid.uuid4().hex[:6]}"
    ex.start()
    started = time.time()
    try:
        payload = task_payload(task["prompt"], key, model=model, provider=args.provider)
        if args.effort:
            payload["reasoning_effort"] = args.effort
        rid = ctl.send_payload(payload)
        steers = list(task.get("steer", []))
        if steers:
            def steer_later():
                for st in steers:
                    time.sleep(float(st.get("after_s", 20)))
                    ctl.send_payload(task_payload(st["text"], key, model=model, provider=args.provider))
            threading.Thread(target=steer_later, daemon=True).start()
        events = ctl.collect(rid, timeout=float(args.timeout) + 60)
    finally:
        ex.stop()
    wall = time.time() - started
    tools, messages, final, terminal = [], [], "", None
    for ev in events:
        t = ev.get("type")
        if t == "tool":
            tools.append({"name": ev.get("name"), "status": ev.get("status"),
                          "args": short(ev.get("args") or ev.get("arguments") or "", 300)})
        elif t == "message":
            messages.append(ev.get("text"))
        elif t in ("done", "run_error", "error"):
            terminal = t
            final = ev.get("final_answer") or ev.get("message") or ""
    result = {
        "id": task["id"], "prompt": task["prompt"], "model": model, "effort": args.effort,
        "wall_s": round(wall, 1), "terminal": terminal, "n_tools": len(tools),
        "tool_names": sorted({x["name"] for x in tools if x["name"]}),
        "tools": tools, "messages": messages, "final": final,
        "checks": task.get("checks", {}), "session_key": key, "state_db": str(EVAL_HOME / "executor-state.db"),
    }
    (out_dir / f"{task['id']}.json").write_text(json.dumps(result, ensure_ascii=False, indent=2))
    (out_dir / f"{task['id']}.events.json").write_text(
        json.dumps(events, ensure_ascii=False, indent=1, default=str))
    return result


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("ids", nargs="*")
    ap.add_argument("--model", default="deepseek/deepseek-v4.1-flash-1017")
    ap.add_argument("--provider", default=None)
    ap.add_argument("--effort", default=None)
    ap.add_argument("--timeout", type=int, default=900)
    ap.add_argument("--label", default="")
    ap.add_argument("--no-browser", action="store_true")
    args = ap.parse_args()
    tasks = json.loads(TASKS.read_text())
    if args.ids:
        tasks = [t for t in tasks if t["id"] in args.ids]
    stamp = time.strftime("%Y%m%d-%H%M%S") + (f"-{args.label}" if args.label else "")
    out_dir = OUT_ROOT / stamp
    out_dir.mkdir(parents=True, exist_ok=True)
    import logging

    logging.basicConfig(level=logging.INFO, filename=str(out_dir / "log.txt"),
                        format="%(asctime)s %(name)s %(levelname)s %(message)s")
    session = account()
    select = make_backend_model_select(session, fetch_models_info(session))
    for task in tasks:
        print(f"=== {task['id']}", flush=True)
        r = run_task(task, args, select, session, out_dir)
        print(f"{r['terminal']} {r['wall_s']}s tools={r['n_tools']} {r['tool_names']}")
        print(short(r["final"], 1500), flush=True)
    print("OUT", out_dir)


if __name__ == "__main__":
    main()
