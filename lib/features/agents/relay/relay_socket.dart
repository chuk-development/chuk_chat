import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:chuk_chat/core/network/websocket_connector.dart'
    as ws_connector;

/// A minimal duplex socket seam: an inbound stream of text frames and a way to
/// send text. Injected so the relay client can run against a fake in tests.
abstract interface class RelaySocket {
  /// Frames arriving from the peer. Each element is the raw String (or bytes)
  /// delivered by the underlying transport.
  Stream<dynamic> get incoming;

  /// Sends one text frame to the peer.
  void send(String data);

  /// Closes the socket.
  Future<void> close();
}

/// A [RelaySocket] that can say whether it still reaches the other end.
///
/// The cloud relay answers a `ping` itself, so one round trip tells a socket
/// that survived the app's time in the background from one the OS or the
/// relay cut while the app was away (bead chuk_chat-kl8x).
///
/// It proves the app-to-relay leg ONLY. A host that restarted and signed in
/// to the relay again under the same device id is not seen here: the relay
/// then sends no `executor_status` `online: false`, and the new host has no
/// traffic key for this controller session. The thread view therefore keeps
/// a probed socket only until the host answers the post-resume replay
/// (`AgentsThreadViewState._awaitHostAfterResume`).
abstract interface class RelaySocketProbe {
  /// True when the far end answered within [timeout]. False at once when the
  /// socket is already known to be gone. Never throws.
  Future<bool> probe(Duration timeout);
}

/// A [RelaySocket] that can carry the client's first message with its own
/// sign-in ([RelayFlightConnector]).
abstract interface class RelayFirstFlight {
  /// True when the first message is on its way already, so the client must not
  /// send it again.
  bool get firstFlightSent;
}

/// Opens a [RelaySocket] to [url] and sends [firstFlight] on it as early as
/// the transport allows. The returned socket says through [RelayFirstFlight]
/// whether it did; one that does not say leaves the sending to the client.
typedef RelayFlightConnector =
    Future<RelaySocket> Function(Uri url, String firstFlight);

/// A controller that can check its live socket without replacing it.
///
/// On a resume the thread view asks this first: a socket that still answers
/// keeps delivering what arrived while the app was away, so the thread paints
/// from it at once instead of waiting for a new dial, a new handshake and a
/// replay (bead chuk_chat-kl8x).
abstract interface class AgentsLinkProbe {
  /// True when the current socket is paired and answered within [timeout].
  /// The answer comes from the relay, not from the host; see
  /// [RelaySocketProbe].
  Future<bool> probeLink({Duration timeout});
}

/// A controller that can drop its socket so the normal reconnect dials a new
/// one and the host gets a new session.
///
/// The thread view asks for this when the host has not confirmed a message
/// twice while the socket says it is paired: then the socket is fine and the
/// SESSION is not. On 2026-11-13 a second connection of the same device had
/// ended the host's session; the host dropped every message and the app
/// reported "did not reach your host" for hours.
abstract interface class AgentsLinkRefresh {
  /// Closes the paired socket and reports the link as closed. No-op when
  /// there is no paired socket.
  Future<void> refreshLink();
}

/// Opens a [RelaySocket] to [url]. Default is [defaultRelaySocketConnector];
/// tests inject one that returns a fake.
typedef RelaySocketConnector = Future<RelaySocket> Function(Uri url);

/// Production connector.
///
/// Certificate pinning is meaningful only for TLS (`wss://`) to our own
/// backend; the Agents host runs on a plain `ws://` (localhost / LAN), which
/// has no certificate to pin. Using the pinned client for a plain `ws://`
/// breaks the connection in release builds (the socket drops mid-pairing), so
/// we branch: pinned connector for `wss://`, a plain WebSocket for `ws://`.
Future<RelaySocket> defaultRelaySocketConnector(Uri url) async {
  final WebSocketChannel channel = url.scheme == 'wss'
      ? await ws_connector.connectWebSocket(url)
      : WebSocketChannel.connect(url);
  await channel.ready;
  return _WebSocketRelaySocket(channel);
}

class _WebSocketRelaySocket implements RelaySocket {
  _WebSocketRelaySocket(this._channel);

  final WebSocketChannel _channel;

  @override
  Stream<dynamic> get incoming => _channel.stream;

  @override
  void send(String data) => _channel.sink.add(data);

  @override
  Future<void> close() async {
    await _channel.sink.close();
  }
}
