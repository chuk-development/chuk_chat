/// The network half of a relay dial, started before anyone needs it (CHAT-444).
///
/// DNS, TCP, TLS and the WebSocket upgrade take four round trips and need
/// nothing but the relay's address. The sign-in after them needs the session,
/// the pairing and the device key. So the app opens the transport the moment it
/// starts or comes back to the front, while the rest is still being read, and
/// the next [AgentsCloudRelaySocket] dial takes it.
///
/// A parked transport is not signed in: no token was sent on it, the relay
/// knows nothing about it, and it is closed when nobody takes it in time.
library;

import 'dart:async';

import 'package:chuk_chat/features/agents/relay/relay_socket.dart';

class AgentsWarmTransport {
  AgentsWarmTransport._(this._opening, this._expiry);

  final Future<_HeldSocket> _opening;
  final Timer _expiry;

  /// By relay address and host. An account with several computers dials the
  /// same address for each, and the transport is for the one in front.
  static final Map<(Uri, String), AgentsWarmTransport> _parked =
      <(Uri, String), AgentsWarmTransport>{};

  /// How long a parked transport waits for its dial. Long enough for a session
  /// refresh on a slow line, short enough to cost nothing.
  static const Duration keep = Duration(seconds: 15);

  /// Opens a transport to [dialUri] and parks it for the next dial to
  /// [hostDeviceId]. A no-op while one is parked.
  /// Never throws: a transport that does not open is dropped, and the dial
  /// then opens its own.
  static void prepare(
    Uri dialUri,
    String hostDeviceId, {
    RelaySocketConnector inner = defaultRelaySocketConnector,
  }) {
    final (Uri, String) key = (dialUri, hostDeviceId);
    if (_parked.containsKey(key)) return;
    final Future<_HeldSocket> opening = Future<RelaySocket>.sync(
      () => inner(dialUri),
    ).then(_HeldSocket.new);
    late final AgentsWarmTransport warm;
    warm = AgentsWarmTransport._(opening, Timer(keep, () => _drop(key)));
    _parked[key] = warm;
    opening.then<void>(
      (_) {},
      onError: (Object _) {
        if (!identical(_parked[key], warm)) return;
        _parked.remove(key);
        warm._expiry.cancel();
      },
    );
  }

  /// Takes the transport parked for [hostDeviceId], or null when there is none. The
  /// future fails when the transport did not open, or died while it waited.
  static Future<RelaySocket>? take(Uri dialUri, String hostDeviceId) {
    final AgentsWarmTransport? warm = _parked.remove((dialUri, hostDeviceId));
    if (warm == null) return null;
    warm._expiry.cancel();
    return warm._opening.then((_HeldSocket socket) {
      if (socket.gone) throw StateError('the warm transport is gone');
      return socket;
    });
  }

  static void _drop((Uri, String) key) {
    final AgentsWarmTransport? warm = _parked.remove(key);
    if (warm == null) return;
    warm._expiry.cancel();
    unawaited(
      warm._opening.then<void>(
        (_HeldSocket s) => s.close(),
        onError: (Object _) {},
      ),
    );
  }

  /// Closes everything that is parked. Tests, and a sign-out.
  static void clear() {
    for (final (Uri, String) key in List<(Uri, String)>.of(_parked.keys)) {
      _drop(key);
    }
  }
}

/// A socket that is listened to from the start, so that a close while it is
/// parked is seen. Frames are held for the reader, in order.
class _HeldSocket implements RelaySocket {
  _HeldSocket(this._inner) {
    _sub = _inner.incoming.listen(
      _frames.add,
      onError: _frames.addError,
      onDone: () {
        gone = true;
        unawaited(_frames.close());
      },
    );
  }

  final RelaySocket _inner;
  final StreamController<dynamic> _frames = StreamController<dynamic>();
  late final StreamSubscription<dynamic> _sub;

  /// Whether the far end closed the socket.
  bool gone = false;

  @override
  Stream<dynamic> get incoming => _frames.stream;

  @override
  void send(String data) => _inner.send(data);

  @override
  Future<void> close() async {
    unawaited(_sub.cancel());
    if (!_frames.isClosed) unawaited(_frames.close());
    await _inner.close();
  }
}
