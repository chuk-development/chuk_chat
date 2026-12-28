# Relay rejoin: instant on resume, back within 10 s after any drop

Two bars. CHAT-444: from app resume, or a cold start with a valid session, to
`paired` in less than 500 ms on a normal link. CHAT-220: back on the channel
within 10 s after any relay drop.

## The timeline (CHAT-444)

Measured on 2026-12-28 with `scripts/agents_relay_timing_probe.py`, on the
owner's LXC host against the live relay (median of 8). A phone link has a
longer round trip, but the same number of them.

| Step | One after the other | One flight |
|---|---|---|
| DNS + TCP + TLS | 57 ms | 55 ms |
| WebSocket upgrade | 197 ms | 199 ms |
| `auth_ok` | 238 ms | 242 ms |
| presence snapshot | 244 ms | 247 ms |
| `controller_challenge` | 329 ms | 297 ms |
| `controller_ready` = `paired` | 413 ms | 390 ms |
| from an open transport to `paired` | 219 ms | 183 ms |
| one sealed round trip to the executor | 91 ms | 94 ms |

So the network was never the 10 s. The fixed waits of the app were. The
totals below are the measured network times plus the fixed waits in the code;
they are not a stopwatch on a phone.

| Case | Before | After |
|---|---|---|
| Cold start, valid session | 413 ms, from the mount of the thread view | 183 ms: `main()` opens the transport |
| Cold start, session older than 1 h | refresh + a full throwaway connect (1.16 s in the relay's access log) + 413 ms | refresh, then 183 ms |
| Resume, dead socket, away over 45 s | 1500 ms probe + 413 ms | 390 ms: no question asked |
| Resume, dead socket, away less | 1500 ms probe + 413 ms | 300 ms probe with the dial beside it, then 183 ms |
| Resume, dead socket of a second computer | 5 s quiet + 3 s pong + 1 s ticks + 250 ms + 413 ms = 9.7 s | 0.5 s tick + 250 ms + 390 ms = 1.1 s; away under 45 s: 1 s more |
| Settled link drops | 250 ms + 413 ms | 390 ms |
| Host back, `online: true` lost | up to 10 s | up to 1 s in the first 10 s |

### What makes it fast

- **Warm transport** (`agents_warm_transport.dart`, `agents_relay_warmup.dart`).
  `main()` and every resume open DNS, TCP, TLS and the upgrade at once and park
  the socket for 15 s. No token is sent on it. The next dial takes it.
- **Session and transport side by side** (`AgentsCloudRelaySocket.connect`).
- **One flight** (`agentsCloudRelayFlightConnector`). `auth` and
  `controller_resume` go out together; the relay reads the frames of a socket
  in order. If the host was offline, the relay refuses the resume, and it goes
  out again when the host is back. The frames are the old ones, so every host
  and relay in the field works.
- **Hedged dial**: a second attempt after 1.5 s, the first to open is used. A
  lost DNS packet otherwise costs the 5 s of the resolver.
- **Suspension by the wall clock** (`AgentsRelayLiveness.frozenDead`). Timers
  stand still in a suspended app. A gap over 45 s means that the relay closed
  its end: the socket closes on its first tick, on every link.
- **The recovery link ends when the session is live** (`SessionRecovery`). It
  does not finish a handshake that nobody needs.
- **A switch to another computer supersedes a running dial**
  (`_supersedeDial`). It was dropped before, and the Sidekick stayed on
  "Connecting…".
- **Relay**: a dead replica holds the presence snapshot for 1 s, not 5 s
  (api_server `cowork_peers.py`, `_PRESENCE_TIMEOUT_SECONDS`).

### Security

The mutual proof is unchanged. The first flight carries only the channel, the
device id, the public key and a fresh nonce, as before. The proof goes out
only after the host's signature over both nonces is verified, and `paired`,
the account token and every sealed frame still wait for `controller_ready`.

### New messages without a wait

The thread view paints from the cache and asks for a delta on every pair. The
other threads follow in the background (`agents_replay_prefetch.dart`): after
each pair and resume, in both halves of the app, one delta at a time, at most
8 threads, the most recent first. Only the computer on the primary link, and
only threads that this device holds already.

## Rejoin after a drop

CHAT-220. On 2026-12-08 the host's relay socket died with no close frame.
The desktop app stayed on "Connecting…" for more than one hour and needed a
restart. This page gives the rules that prevent that.

## The bar

While the app and the host are online, the app is back on the channel within
10 s after any relay drop. No restart is necessary. The UI says "offline"
only when the relay says that the host is offline.

## What failed

1. The cloud dial had no time limit. `AgentsCloudRelaySocket.connect` waited
   for the session refresh and for the WebSocket upgrade with no timeout. A
   dial that got no answer kept the relay client in `connecting`. The thread
   view does not dial again while a dial runs (`_busy`), so it never dialled
   again.
2. A host that dials again under the same device id before the relay sees
   its old socket die replaces its registration. The relay then sends only
   `executor_status online: true`, never `online: false`
   (`api_server/routers/cowork/cowork_relay.py`, `unregister_executor`). The
   app kept a socket whose host session was gone.
3. A half-open app socket was found only by the dart:io ping (20 s interval,
   up to 40 s).
4. `AgentsQueuedMarks.clearMark` writes through
   `AgentsChatStore.replaceThread`, and `_retainQueueMarks` copied the stored
   mark back onto the row. A queue mark could never come off, so a delivered
   prompt kept "Waiting for network · Retry · Delete".

## How each drop is handled

All in `lib/features/agents/relay/agents_cloud_relay.dart` unless named.

| Drop | Detection | Then |
|---|---|---|
| Own socket closes, relay redeploy | `onDone` at once | thread view dials (see Redial) |
| Half-open socket in use | no frame 3 s after a ping: close (`AgentsRelayLiveness`) | same |
| Half-open socket, idle | ping after 5 s of quiet (or at once on a send); no frame in 3 s: close | ≤ 9 s + redial |
| App was suspended | the first tick sees the clock gap: over 45 s it closes, from 3 s on it pings with a 1 s limit | redial |
| Host gone (`online: false`) | close at once; host added to `offlineHosts` | the new dial waits for the host |
| Host back on a new session (`online: true` while ready) | close at once | new dial, new `controller_resume` |
| Host offline at dial time | presence snapshot | the socket stays open and waits for `online: true` (presence query every 1 s for 10 s, then every 10 s, at most 60 s, then one more try) |
| Dial or session refresh with no answer | 20 s limit (`_bounded`) | the dial fails, the thread view dials again |

Redial (`lib/features/agents/thread/agents_thread_view.dart`, `_scheduleAutoReconnect`):
at once when the link was settled (up at the last 8 s watchdog tick), else
250 ms, 500 ms, 1 s, 2 s, then 4 s at most. A return of the network dials at once. A refused sign-in waits 30 s.
Secondary computers (`agents_host_links.dart`) use the same curve and dial
on the drop itself, not on the 15 s tick.

## Worst case while both ends are online

- Detection: 3 s quiet + 3 s pong limit + 1 s of ticks = 7 s
  (`AgentsRelayLiveness.worstDetection`).
- First redial: at once, or 0.25 s for a link that came up a moment ago.
- Handshake (TLS, `auth`, presence, `controller_resume`): about 1 s on a
  normal link.

That is about 8.5 s. A relay that is down for longer: the app dials at
most 4 s after it is back, plus the handshake. A host that comes back:
`online: true` releases the waiting socket at once; a lost delta is found by
the next presence query (1 s, or 10 s after a longer absence).

## Cost

- No ping while frames flow (a streaming run sends none).
- In use (a send or a relayed frame in the last 30 s): one ping per 3 s of
  quiet.
- Idle: one ping per 5 s of quiet (a few bytes; keeps the 10 s bar while idle).
- Host offline: no redials; one open socket, ten presence queries in the first
  10 s and then one per 10 s.
- Each resume opens one more transport. It closes when the host answers on the
  old socket, or after 15 s.

## UI

`AgentsCloudRelaySocket.offlineHosts` holds the hosts the relay last said are
offline. A host leaves the set only on `online: true` or a presence snapshot
that names it, so the state does not blink between two dials. The shell
panel, the reconnect bar and the turn line (`AgentsTurnPhase.hostOffline`)
say "offline" only for a host in this set. A dial that fails says
"Connecting…".

## Outbox

- When the link comes back (the transition into `paired`), every queued
  prompt goes out at once, also one that still waits out a backoff
  (`AgentsTaskOutbox.flush(ignoreBackoff: true)`), and one the host never
  confirmed (`AgentsPendingTasks.notConfirmedError`). The host dedupes the
  `task_id`, so a copy it holds is answered `duplicate`.
- A send that fails because the link went down counts no attempt
  (`OutboxSendDeferred`).
- `AgentsTaskOutbox.settle` removes every entry of a `task_id` and clears its
  mark. It runs on a held `task_ack` (`accepted` or `duplicate`) and on the
  first live sign of the run (`user_saved`, heartbeat, live `done`), in
  `AgentsOutboxFlusher._onInbound`.

## Tests

- `test/services/agents/agents_relay_time_budget_test.dart`: the 500 ms bar
  with real latencies on a fake clock; each fixed wait that returns fails it.
- `test/services/agents/agents_replay_prefetch_test.dart`: the background
  deltas.
- `test/services/agents/agents_relay_rejoin_test.dart`: each drop on a fake
  clock.
- `test/services/agents/agents_cloud_relay_stuck_dial_test.dart`: the dial
  limit.
- `test/features/agents/thread/agents_thread_view_test.dart` (group "persistent
  pairing"): redial times and the offline bar.
- `test/services/agents/agents_relay_links_test.dart`: secondary computers.
- `test/services/agents/agents_outbox_rejoin_test.dart`: outbox and marks.
- `test/services/storage/chat_origin_routing_test.dart`: a cleared mark
  stays off.
