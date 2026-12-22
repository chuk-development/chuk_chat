"""End-to-end probe of one Agents run, outside the app (CHAT-88).

A real Executor (the host's code), the account's real model route through
api.chuk.chat, a loopback controller. Its own state dir and workdir. The
account session is used WITHOUT a refresh token, so nothing can rotate the
owner's login. With --fastmail it shares the host's grant file and its file
lock (CHAT-385), so a refresh here cannot kill the host's Fastmail sign-in.
Prints only frame types, tool names, statuses and the answer.

  agents/host/.venv/bin/python scripts/agents_e2e_probe.py "<prompt>" [--fastmail]
"""
import base64, json, sys, time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "agents/executor/tests"))
from wiring import paired_channel  # noqa: E402

from chuk_agents_executor import ControllerSession, Executor, loopback_pair
from chuk_agents_executor.backend import make_backend_model_select
from chuk_agents_executor.protocol import task_payload
from chuk_agents_runtime.backend import SupabaseSession, fetch_models_info
from chuk_agents_sandbox import LocalEnvironment

ROOT = Path.home() / ".local/share/chuk-agents"
HERE = Path(__file__).resolve().parents[1] / "_scratch" / "agents_e2e_probe"
HERE.mkdir(parents=True, exist_ok=True)

def account():
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "agents/host/src"))
    from chuk_agents_host.account_store import AccountStore
    t = AccountStore(ROOT / "account.json").token() or {}
    assert t.get("expires_at", 0) > time.time() + 120, "account token too old"
    return SupabaseSession(
        access_token=t["access_token"], refresh_token="",  # never refresh
        supabase_url=t["supabase_url"], anon_key=t["anon_key"],
        expires_at=float(t["expires_at"]),
    )

def fastmail_entry():
    """The host's live Fastmail grant, for this run.

    CHAT-385: this process refreshes the grant too. It MUST use the host's own
    grant file (same key, same file lock), never a private copy: a copy that
    rotates the token makes the host spend the old one, and Fastmail then
    revokes the whole sign-in. With the shared file, every refresh here is
    written back before the host can use the grant again.
    """
    from chuk_agents_runtime import mcp_client
    from chuk_agents_host.secrets_key import mcp_grants_at_rest_key
    from chuk_agents_host.identity import load_or_create_identity
    ident = load_or_create_identity(ROOT / "host_device.key")
    mcp_client.GRANTS.set_key(mcp_grants_at_rest_key(ident))
    mcp_client.GRANTS.set_path(ROOT / "mcp-grants.json")
    for r in mcp_client.GRANTS.health():
        if r["name"] == "Fastmail" and r["state"] != "dead":
            break
    else:
        return None
    with mcp_client.GRANTS._lock:  # noqa: SLF001 — a script, read under the store lock
        records = list(mcp_client.GRANTS._load().values())  # noqa: SLF001
    for r in records:
        if r.get("name") == "Fastmail" and r.get("dead") != r.get("current"):
            return {"id": "fastmail", "name": "Fastmail", "url": r["url"],
                    "oauth": {k: r[k] for k in ("refresh_token", "token_endpoint", "client_id", "resource", "scope") if r.get(k)}}
    return None

def main():
    prompt = sys.argv[1]
    # Before the Executor: it would give the grant store a private file.
    fastmail = fastmail_entry() if "--fastmail" in sys.argv else None
    session = account()
    models = fetch_models_info(session)
    select = make_backend_model_select(session, models)
    channel = paired_channel()
    c_ep, e_ep = loopback_pair()
    (HERE / "ws").mkdir(exist_ok=True)
    ex = Executor(name="probe", endpoint=e_ep, opener=channel.executor.opener,
                  sealer=channel.executor.sealer,
                  environment=LocalEnvironment(workdir=str(HERE / "ws")),
                  db_path=str(HERE / "state.db"),
                  model_factory=lambda: select("deepseek/deepseek-v4.1-flash-1017", None, None),
                  model_select=select)
    ctl = ControllerSession(endpoint=c_ep, sealer=channel.controller.sealer, opener=channel.controller.opener)
    ex.start()
    try:
        payload = task_payload(prompt, "local:Mail:probe:1",
                               model="deepseek/deepseek-v4.1-flash-1017", provider="ionstream/flex")
        if "--fastmail" in sys.argv:
            payload["mcp_servers"] = [fastmail] if fastmail else []
        rid = ctl.send_payload(payload)
        events = ctl.collect(rid, timeout=300.0)
        for ev in events:
            t = ev.get("type")
            if t == "tool":
                res = str(ev.get("result") or "")
                print("TOOL", ev.get("name"), ev.get("status"), "auth_required" if "auth_required" in res else "")
            elif t == "message":
                print("MESSAGE", ev.get("text"))
            elif t in ("done", "run_error", "error"):
                print("TERMINAL", t, ev.get("reason"), "|", (ev.get("final_answer") or ev.get("message") or "")[:400])
    finally:
        ex.stop()

main()
