# Relay rejoin: back on the channel within 10 s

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
| Own socket closes, relay redeploy | `onDone` at once | thread view dials after 250 ms |
| Half-open socket in use | no frame 3 s after a ping: close (`AgentsRelayLiveness`) | same |
| Half-open socket, idle | ping after 5 s of quiet (or at once on a send); no frame in 3 s: close | ≤ 9 s + redial |
| Host gone (`online: false`) | close at once; host added to `offlineHosts` | the new dial waits for the host |
| Host back on a new session (`online: true` while ready) | close at once | new dial, new `controller_resume` |
| Host offline at dial time | presence snapshot | the socket stays open and waits for `online: true` (presence query every 10 s, at most 60 s, then one more try) |
| Dial or session refresh with no answer | 20 s limit (`_bounded`) | the dial fails, the thread view dials again |

Redial (`lib/features/agents/thread/agents_thread_view.dart`, `_scheduleAutoReconnect`):
250 ms, 500 ms, 1 s, 2 s, then 4 s at most. A refused sign-in waits 30 s.
Secondary computers (`agents_host_links.dart`) use the same curve and dial
on the drop itself, not on the 15 s tick.

## Worst case while both ends are online

- Detection: 3 s quiet + 3 s pong limit + 1 s of ticks = 7 s
  (`AgentsRelayLiveness.worstDetection`).
- First redial: 0.25 s.
- Handshake (TLS, `auth`, presence, `controller_resume`): about 1 s on a
  normal link.

That is about 8.5 s. A relay that is down for longer: the app dials at
most 4 s after it is back, plus the handshake. A host that comes back:
`online: true` releases the waiting socket at once; a lost delta is found by
the next presence query (10 s).

## Cost

- No ping while frames flow (a streaming run sends none).
- In use (a send or a relayed frame in the last 30 s): one ping per 3 s of
  quiet.
- Idle: one ping per 5 s of quiet (a few bytes; keeps the 10 s bar while idle).
- Host offline: no redials; one open socket and one presence query per 10 s.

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
