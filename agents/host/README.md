# cowork-host

A runnable **host** for the whole Agents platform on one machine.

By default it reaches the app through the **cloud relay**
(`wss://api.chuk.chat/v2/relay/ws`): the host dials *out*, so a phone on mobile
data can reach it and neither end has to be addressable. The old blind loopback
relay is still here as the same-machine developer path, behind `--local-relay`.

It bundles four things into one process:

1. a **pipe to the app** — the cloud relay by default, or a **blind localhost
   relay** (a `websockets` server on `127.0.0.1:<port>`) with `--local-relay`,
   which routes JSON messages verbatim between two parties on the same channel;
2. an **agent roster** (`chuk_agents_manager`) with a persistent workspace per agent;
3. the **pairing initiator** (`chuk_agents_crypto`, §15) — it prints a short human code
   the Agents app types in to establish an E2E channel key + mutual device trust;
4. a **task server** that runs the real `chuk_agents_executor` Executor (agent loop +
   sandbox + encrypted frames) under the `chuk_agents_manager` supervisor.

The Dart app implements the *other* end of the same local relay protocol.

For JavaScript pages, an operator can enable
[Firecrawl Local on the host](firecrawl/README.md). Static page reads work
without it. The optional paid fallback starts disabled.

## Run it

```bash
cd host
uv run cowork-host            # cloud relay (the default)
uv run cowork-host --local-relay --port 8787   # same-machine development
```

You will see a QR code, the link it encodes, and the code to type:

```
  Scan this with the Agents app:

    <QR block>

  ...or paste this link into the app:  cowork://pair?c=<pairing channel>&k=<code>&r=wss%3A%2F%2Fapi.chuk.chat

  Open the Agents app, Connect to  wss://api.chuk.chat/v2/relay/ws  and enter code:  1a2b3c4d5e6f7a8b-428913
```

Scan it to pair, then drive the agent from your phone. The QR is the default
mobile path; the code is the fallback when the camera is not available.

Useful flags: `--relay-url` (a self-hosted backend — it rides in the QR, so no
rebuild), `--no-qr`, `--qr-light` (a light-background terminal), `--pair` (forget
the stored pairing and mint one fresh code).

### Pair with the install command (token)

The logged-in Chuk app makes a one-time install token and shows one command:

```bash
curl -fsSL https://api.chuk.chat/agents/install.sh | bash -s -- --token=<P>-<D>
```

The script behind it is `scripts/agents-bootstrap.sh`. It installs uv if it is
missing, gets `agents/` and `scripts/` into `$AGENTS_HOME/src`, runs
`scripts/install.sh`, and then becomes `agents-host connect` (`exec`) with the
token in `$AGENTS_INSTALL_TOKEN`. Other options go to `install.sh` (for example
`--no-runtime`, `--no-service`, `--dry-run`). `--ref`, `--source DIR` and
`--no-connect` are for the bootstrap.

Every local user can read a command line (`/proc/<pid>/cmdline`). A token in a
command line that lives for 30 minutes lets another local user with a Chuk
account claim the channel first and pair this computer to that account. So:

- `connect` reads the token from `$AGENTS_INSTALL_TOKEN` (only the same user
  can read an environment) and removes the variable at once, so no child
  process gets it. `--token` still works for manual use and wins over the
  variable, but it is visible to other local users while `connect` runs.
- The bootstrap starts itself again at once with the token in the environment
  and not on its command line. At the end it replaces itself with
  `agents-host connect` (`exec`). The installer and its children do not get
  the variable. The token is on a command line only for the first moment of
  `bash -s -- --token=...`, before the restart.

The token has a fixed shape: `P` is 64 lower-case hex characters, `D` is
8 digits. `P` is the relay pairing channel and also the §15 channel id, so the
pairing code is the token itself. The app claims channel `P` with its login and
joins with the code `P-D`. So only the app that made the token can pair this
host.

With `--token`, `connect`:

- replaces a stored pairing and the account token (the same as `--pair`);
- shows no code and no QR, only "Waiting for the Chuk app to confirm this
  computer...";
- parks on the same channel `P` again when the relay drops it after five
  minutes, until the wait ends;
- waits 30 minutes by default (`--timeout` changes this). Then it says "The
  install command expired" and exits with 1;
- exits with 2 on a malformed token. The token is never printed or logged.

Manual use without the command line: `AGENTS_INSTALL_TOKEN=<P>-<D> agents-host connect`.

### How the host authenticates to the relay

The relay wants a Supabase JWT, and a brand-new host has no account. So:

1. **First pairing:** the host presents no token at all, only a 256-bit
   CSPRNG pairing channel — the bearer capability in the QR. The relay *parks*
   that socket: until a logged-in app claims the channel it may send only
   `{"type":"ping"}`, so the host queues its hello instead of spending it. The
   claim arrives as `{"type":"cowork_pair_bound"}` and releases the queue; §15
   then runs E2E over that channel, so a malicious relay still cannot MITM. A
   channel nobody claims within five minutes dies
   (`{"type":"cowork_pair_expired"}` + `close(1008)`), and the host mints a fresh
   channel and a fresh code and prints them rather than retrying a dead one.
   With an install token the host parks on the same channel again instead,
   because the app waits on that channel.
2. **Ever after:** the app provisions the account token in the first sealed frame
   (§15 step 7). It is stored `0600` in `account.json` next to `paired.json`, and
   every later connect is the ordinary `{"type":"auth","token":...}` handshake.
   The unauthenticated path runs **once per host**.

## Debugging a slow or broken run

Start the host with `AGENTS_TRACE=1` (structure) and, for what the agent
actually ran, `AGENTS_TRACE_CONTENT=1` (tool arguments, clipped results and
model text, secrets scrubbed). Then:

```bash
agents-host debug                 # live page on http://127.0.0.1:8791/
agents-host trace --last          # text report in the terminal
agents-host trace <run> --json    # the same timeline as JSON
```

The page opens on Chats: pick an agent, then a chat
(`/chat/<session key>`), and read what the agent thought, wrote, and which
exact command or code each tool call ran, with its result and time (from the
state store, so old chats work too). Runs is the per-run waterfall. JSON:
`/api/agents`, `/api/chats/<key>/transcript`, `/api/runs`, `/api/runs/<id>`.
Everything is read-only.
Details: `docs/PYDANTIC_AI_LOOP.md`, section "Tracing".

### Agents on the cloud box

The page shows only the host it runs on. Agents on the cloud box (peer host
"Cloud", for example "OSS Models") are empty in the PC's UI. To read them,
run on the PC:

```bash
scripts/agents_box_debug.py       # http://127.0.0.1:8793/
```

It reaches the box's own debug UI as PC -> dps -> box over SSH (the ops admin
key forbids port forwarding, so each GET is one `curl` on the box, about
0.25 s). It starts `agents-host debug` on the box when it is not running (the
box reboots every night). `--box` / `--ip` pick another box; the owner's box
is the default. The box writes its trace because of the drop-in
`/etc/systemd/system/chuk-agents-host.service.d/50-trace.conf`
(`AGENTS_TRACE=1`, `AGENTS_TRACE_CONTENT=1`, set 2026-12-18, CHAT-336);
remove it and restart `chuk-agents-host` to turn the trace off.

## The party protocol (the same on both pipes)

- On connect a party sends `{"type":"join","channel":"<id>","role":"executor"|"controller"}`.
  The relay pairs the two roles on a channel and forwards everything after, blind.
- Pairing envelopes: `{"type":"pairing","step":"commit|pubkey|reveal|confirm-d|confirm-c|device-d|device-c","data":{...}}`.
- Sealed frames: `{"type":"frame","frame":"<base64 of a sealed Agents frame>"}`
  — token provisioning, tasks, and streamed results all ride sealed frames.

The host is the **executor** role and the pairing **initiator**; the app is the
**controller** role and the pairing **joiner**.

On the cloud relay these exact messages ride inside one `cowork_relay` frame
each — `{"req_id":"<hex>","type":"cowork_relay","payload":"<the JSON above>"}` —
and the relay never reads the payload. Nothing about the ceremony or the seal
changes with the pipe; see `docs/notes/implemented/2026-09-09-plan-cloud-pairing-transport.md`.

## Agent mail

The agent has its own email address (`docs/AGENT_MAIL.md`). The host fetches
new mail when it starts, when the relay connects, when the relay sends an
`agent_mail` frame, and every 5 minutes (`chuk_agents_host/agent_mail.py`).
Mail from the owner or a trusted contact starts one run of the host's own
agent. Mail from an unknown sender starts a restricted run that can only
read that mail, write a note, write a reply draft and archive it (at most 20
per day, counted in `agent_mail.json`). Mail is off when `AGENTS_AGENT_MAIL=0`
is set, and also when the host has no account session.

The server stores every mail sealed to the user's mail key. The app hands the
private key to the host in the sealed `agent_mail_key` frame; the host keeps
it in `agent_mail_key.enc` (AES-256-GCM under a key derived from the host
identity, mode 0600) and opens the mail itself. Until the key arrives the host
claims no mail and the mail tools say "open the app once to set up the
mailbox".
