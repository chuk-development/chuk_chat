#!/usr/bin/env python3
"""Ask production Supabase: SQL, Management API, logs, advisors.

    scripts/supabase_inspect.py sql "select 1"
    scripts/supabase_inspect.py logs "<ClickHouse SQL on the logs table>" [hours]
    scripts/supabase_inspect.py get /advisors/security      # or /advisors/performance

Logs (since 2026-09): `GET /analytics/endpoints/logs`, ClickHouse SQL only,
one table `logs` with columns timestamp, event_message, severity_text,
source ('postgres_logs', 'edge_logs', 'auth_logs', ...) and the map
log_attributes. `logs.all` and per-source tables are gone. Timestamps must
be `YYYY-MM-DDTHH:MM:SSZ`. The endpoint throttles (429); this retries.

The token is the Supabase CLI login in the keyring (never printed).
"""
import datetime
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check_prod_migrations as c  # noqa: E402

BASE = f"https://api.supabase.com/v1/projects/{c.PROJECT}"


def _get(tok: str, path: str):
    req = urllib.request.Request(
        BASE + path, headers={"Authorization": f"Bearer {tok}", "User-Agent": c.USER_AGENT}
    )
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        return {"http": e.code, "body": e.read().decode()[:2000]}


def get(tok: str, path: str):
    for _ in range(8):
        out = _get(tok, path)
        if not (isinstance(out, dict) and out.get("http") == 429):
            return out
        time.sleep(15)
    return out


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    tok = c._token()
    if not tok:
        print("no Supabase CLI login in the keyring", file=sys.stderr)
        return 1
    mode, arg = sys.argv[1], sys.argv[2]
    if mode == "sql":
        try:
            out = c._query(tok, arg)
        except urllib.error.HTTPError as e:
            out = {"http": e.code, "body": e.read().decode()[:3000]}
    elif mode == "get":
        out = get(tok, arg)
    elif mode == "logs":
        hours = int(sys.argv[3]) if len(sys.argv) > 3 else 24
        end = datetime.datetime.now(datetime.timezone.utc)
        start = end - datetime.timedelta(hours=hours)
        fmt = "%Y-%m-%dT%H:%M:%SZ"
        q = urllib.parse.urlencode(
            {"sql": arg, "iso_timestamp_start": start.strftime(fmt), "iso_timestamp_end": end.strftime(fmt)}
        )
        out = get(tok, "/analytics/endpoints/logs?" + q)
    else:
        print(__doc__)
        return 2
    print(json.dumps(out, indent=1, default=str))
    return 0


if __name__ == "__main__":
    sys.exit(main())
