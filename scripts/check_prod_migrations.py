#!/usr/bin/env python3
"""Checks that Supabase migrations are applied in production.

Why: on 2026-12-05 the CHAT-177 migration (`cowork_pairings.host_id`) had
been on master for two weeks and was never applied. The app asked for a
column that did not exist, the pairing restore failed on every device, and
a second install showed the cloud computer setup instead of the paired PC.
Nothing noticed, because migrations are applied by hand (docs/DATABASE.md).

What it checks, per migration file: every table it creates, every column it
adds, every function and every policy it creates must exist in production.
That is a heuristic over the SQL text, not a replay, but it catches the
"file committed, SQL never run" mistake.

    scripts/check_prod_migrations.py --range <base>..<head>   # files changed
    scripts/check_prod_migrations.py --all                    # every file
    scripts/check_prod_migrations.py <file.sql> ...

Exit 1 when something is missing. Exit 0 with a warning when production
cannot be asked (no Supabase CLI login in the keyring, no network): this
check must never block a push from a machine without the token.

The token is the Supabase CLI login in the Secret Service keyring; it is
read in-process and never printed.
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request

PROJECT = "xooposctxswumvgtyqlg"
MIGRATIONS = "supabase/migrations"
ENDPOINT = f"https://api.supabase.com/v1/projects/{PROJECT}/database/query"
# Cloudflare in front of the API answers 403 (error 1010) without a CLI UA.
USER_AGENT = "SupabaseCLI/2.72.8"

_IDENT = r'"?(?:public\.)?"?(\w+)"?'


def _token() -> str | None:
    try:
        import secretstorage  # type: ignore
    except ImportError:
        return None
    try:
        conn = secretstorage.dbus_init()
        for col in secretstorage.get_all_collections(conn):
            if col.is_locked():
                continue
            for item in col.search_items({"service": "Supabase CLI"}):
                tok = item.get_secret().decode()
                if tok.startswith("go-keyring-base64:"):
                    tok = base64.b64decode(tok.split(":", 1)[1]).decode()
                return tok
    except Exception:  # noqa: BLE001 - no keyring is "cannot check"
        return None
    return None


def _query(token: str, sql: str) -> list[dict]:
    req = urllib.request.Request(
        ENDPOINT,
        data=json.dumps({"query": sql}).encode(),
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
            "User-Agent": USER_AGENT,
        },
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)


def _strip_comments(sql: str) -> str:
    sql = re.sub(r"/\*.*?\*/", " ", sql, flags=re.S)
    return re.sub(r"--[^\n]*", " ", sql)


def objects(sql: str) -> list[tuple[str, str, str | None]]:
    """(kind, name, column) for what a migration creates."""
    sql = _strip_comments(sql)
    found: list[tuple[str, str, str | None]] = []
    for m in re.finditer(
        r"create\s+table\s+(?:if\s+not\s+exists\s+)?" + _IDENT, sql, re.I
    ):
        found.append(("table", m.group(1), None))
    for m in re.finditer(
        r"alter\s+table\s+(?:if\s+exists\s+)?(?:only\s+)?" + _IDENT + r"(.*?);",
        sql,
        re.I | re.S,
    ):
        table, body = m.group(1), m.group(2)
        for c in re.finditer(
            r"add\s+column\s+(?:if\s+not\s+exists\s+)?\"?(\w+)\"?", body, re.I
        ):
            found.append(("column", table, c.group(1)))
    # pg_temp functions are session helpers of the migration itself; they
    # never exist in production after it ran.
    for m in re.finditer(
        r"create\s+(?:or\s+replace\s+)?function\s+(?!pg_temp\.)" + _IDENT,
        sql,
        re.I,
    ):
        found.append(("function", m.group(1), None))
    for m in re.finditer(
        r'create\s+policy\s+"([^"]+)"\s+on\s+"?(?:(\w+)"?\.)?"?(\w+)"?',
        sql,
        re.I,
    ):
        schema = m.group(2) or "public"
        found.append(("policy", f"{schema}.{m.group(3)}", m.group(1)))
    return found


def _check_sql(kind: str, name: str, extra: str | None) -> str:
    def lit(v: str) -> str:
        return "'" + v.replace("'", "''") + "'"

    if kind == "table":
        return (
            "exists(select 1 from information_schema.tables "
            f"where table_schema='public' and table_name={lit(name)})"
        )
    if kind == "column":
        return (
            "exists(select 1 from information_schema.columns "
            f"where table_schema='public' and table_name={lit(name)} "
            f"and column_name={lit(extra or '')})"
        )
    if kind == "function":
        return f"exists(select 1 from pg_proc where proname={lit(name)})"
    schema, table = name.split(".", 1)
    return (
        "exists(select 1 from pg_policies "
        f"where schemaname={lit(schema)} and tablename={lit(table)} "
        f"and policyname={lit(extra or '')})"
    )


def _changed_files(rng: str) -> list[str]:
    out = subprocess.run(
        ["git", "diff", "--name-only", "--diff-filter=AM", rng, "--", MIGRATIONS],
        capture_output=True,
        text=True,
        check=True,
    ).stdout
    return [f for f in out.split() if f.endswith(".sql")]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("files", nargs="*")
    ap.add_argument("--range", help="git range, e.g. origin/master..HEAD")
    ap.add_argument("--all", action="store_true")
    args = ap.parse_args()

    files = list(args.files)
    if args.range:
        files += _changed_files(args.range)
    if args.all:
        files += sorted(
            os.path.join(MIGRATIONS, f)
            for f in os.listdir(MIGRATIONS)
            if f.endswith(".sql")
        )
    if not files:
        return 0

    checks: list[tuple[str, str, str, str | None]] = []
    for path in files:
        if not os.path.exists(path):
            continue
        with open(path, encoding="utf-8") as fh:
            for kind, name, extra in objects(fh.read()):
                checks.append((path, kind, name, extra))
    if not checks:
        return 0

    token = _token()
    if token is None:
        print(
            "check_prod_migrations: no Supabase CLI login in the keyring; "
            f"NOT checked: {', '.join(sorted(set(files)))}",
            file=sys.stderr,
        )
        return 0
    sql = " union all ".join(
        f"select {i} as i, {_check_sql(k, n, e)} as ok"
        for i, (_, k, n, e) in enumerate(checks)
    )
    try:
        rows = _query(token, sql)
    except (urllib.error.URLError, TimeoutError, ValueError) as error:
        print(
            f"check_prod_migrations: production not reachable ({error}); "
            "NOT checked.",
            file=sys.stderr,
        )
        return 0

    missing = [checks[r["i"]] for r in rows if not r["ok"]]
    if not missing:
        print(f"check_prod_migrations: {len(checks)} objects present in production.")
        return 0
    print("check_prod_migrations: NOT applied in production:", file=sys.stderr)
    for path, kind, name, extra in missing:
        what = f"{name}.{extra}" if kind == "column" else (
            f'"{extra}" on {name}' if kind == "policy" else name
        )
        print(f"  {os.path.basename(path)}: {kind} {what}", file=sys.stderr)
    print(
        "Apply the SQL first (docs/DATABASE.md, 'Applying a migration to "
        "production'), then push. Skip once: NO_MIGCHECK=1 git push",
        file=sys.stderr,
    )
    return 1


if __name__ == "__main__":
    sys.exit(main())
