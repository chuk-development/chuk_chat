// CHAT-220, requirement 1: after any relay drop the app is back on the
// channel within 10 s while app and host are online. This file proves the
// socket half on a fake clock (testWidgets time): how fast each kind of drop
// turns into a close, or into a ready socket again. The redial half (how
// fast a close is dialled again) is in agents_thread_view_rejoin_test.dart.
//
// The bound, per case:
//   own socket closes (close frame, FIN, relay redeploy)  -> close at once
//   half-open socket in use     -> close within activeQuiet + pongTimeout
//                                  + 2 ticks = 3 + 3 + 1 = 7 s
//   half-open socket, idle      -> found within pongTimeout + tick = 3.5 s of
//                                  the next send
//   host socket dies, host back on a new session -> close on `online: true`
//   host offline when the app dials -> the socket waits, and is ready the
//                                  moment the relay says `online: true`
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/agents/relay/agents_cloud_relay.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';

const String _host = 'host-device-uuid';

/// The relay end of one socket. [online] is what its presence says; it
/// answers `ping` and the presence query while [alive].
class _Relay implements RelaySocket {
  _Relay({this.online = true});

  bool online;
  bool alive = true;
  final List<Map<String, dynamic>> sent = <Map<String, dynamic>>[];
  final StreamController<dynamic> _toApp =
      StreamController<dynamic>.broadcast();
  bool closed = false;

  int get pings => sent.where((f) => f['type'] == 'ping').length;

  @override
  Stream<dynamic> get incoming => _toApp.stream;

  @override
  void send(String data) {
    final Map<String, dynamic> frame = jsonDecode(data) as Map<String, dynamic>;
    sent.add(frame);
    if (!alive) return; // Half-open: the bytes go nowhere.
    switch (frame['type']) {
      case 'auth':
        deliver(<String, dynamic>{'type': 'auth_ok'});
        deliver(_presence());
      case 'ping':
        deliver(<String, dynamic>{'type': 'pong'});
      case 'cowork_presence':
        deliver(_presence());
    }
  }

  Map<String, dynamic> _presence() => <String, dynamic>{
    'type': 'cowork_presence',
    'executors': <Map<String, dynamic>>[
      if (online) <String, dynamic>{'device_id': _host, 'online': true},
    ],
  };

  void deliver(Map<String, dynamic> frame) {
    if (!_toApp.isClosed) _toApp.add(jsonEncode(frame));
  }

  /// The relay goes away cleanly (a redeploy, a close frame).
  Future<void> drop() => _toApp.close();

  @override
  Future<void> close() async {
    closed = true;
    if (!_toApp.isClosed) await _toApp.close();
  }
}

class _Session implements AccountSessionSource {
  static const AccountSession _session = AccountSession(
    accessToken: 'jwt-1',
    refreshToken: 'refresh-1',
    userId: 'user-1',
  );

  @override
  AccountSession? current() => _session;

  @override
  Future<AccountSession?> refresh() async => _session;
}

const AgentsRelayLiveness _liveness = AgentsRelayLiveness();

Future<AgentsCloudRelaySocket> _connect(_Relay relay) =>
    AgentsCloudRelaySocket.connect(
      address: AgentsCloudRelayAddress.forHost(
        base: Uri.parse('wss://api.chuk.chat'),
        targetDeviceId: _host,
      ),
      deviceId: 'app-device-uuid',
      sessionSource: _Session(),
      inner: (_) async => relay,
      liveness: _liveness,
    );

/// Connects on the fake clock: the handshake waits on real futures only.
Future<AgentsCloudRelaySocket> _connectNow(
  WidgetTester tester,
  _Relay relay,
) async {
  AgentsCloudRelaySocket? socket;
  unawaited(_connect(relay).then((s) => socket = s));
  for (var i = 0; i < 20 && socket == null; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(socket, isNotNull, reason: 'the handshake finished');
  return socket!;
}

void main() {
  setUp(AgentsCloudRelaySocket.resetClaimCache);

  test('the documented worst detection time is within the 10 s bar', () {
    expect(_liveness.worstDetection, const Duration(seconds: 7));
    expect(
      _liveness.worstDetection + const Duration(seconds: 3),
      lessThanOrEqualTo(const Duration(seconds: 10)),
      reason: 'detection + first redial (0.25 s) + handshake must fit',
    );
  });

  testWidgets('own socket closes: the reader sees it at once', (tester) async {
    final relay = _Relay();
    final socket = await _connectNow(tester, relay);
    var done = false;
    socket.incoming.listen((_) {}, onDone: () => done = true);
    await relay.drop(); // A relay redeploy: the server closes the socket.
    await tester.pump();
    expect(done, isTrue);
    await socket.close();
  });

  testWidgets('a half-open socket in use closes within 7 s', (tester) async {
    final relay = _Relay();
    final socket = await _connectNow(tester, relay);
    var done = false;
    socket.incoming.listen((_) {}, onDone: () => done = true);
    socket.send('{"type":"frame"}'); // In use.

    // While it answers, a quiet socket only pings, it never closes.
    await tester.pump(const Duration(seconds: 10));
    expect(done, isFalse);
    expect(relay.pings, greaterThan(0));

    // Now no frame ever comes back, and no close frame either.
    relay.alive = false;
    socket.send('{"type":"frame"}');
    await tester.pump(_liveness.worstDetection);
    expect(done, isTrue, reason: 'closed within the worst detection time');
    expect(relay.closed, isTrue);
  });

  testWidgets('an idle socket pings rarely, and a send checks it at once', (
    tester,
  ) async {
    final relay = _Relay();
    final socket = await _connectNow(tester, relay);
    var done = false;
    socket.incoming.listen((_) {}, onDone: () => done = true);

    // The first 30 s after the dial count as "in use"; after that the
    // socket is idle and pings once per idle interval only (no spam).
    await tester.pump(_liveness.activeWindow);
    final int before = relay.pings;
    await tester.pump(const Duration(seconds: 60));
    expect(relay.pings - before, lessThanOrEqualTo(12));
    final int idlePings = relay.pings;
    expect(done, isFalse);

    // The socket died while idle. The first send asks at once.
    relay.alive = false;
    socket.send('{"type":"frame"}');
    expect(relay.pings, idlePings + 1);
    await tester.pump(_liveness.pongTimeout + _liveness.tick);
    expect(done, isTrue);
  });

  testWidgets('a socket that dies while idle closes within 10 s', (
    tester,
  ) async {
    final relay = _Relay();
    final socket = await _connectNow(tester, relay);
    var done = false;
    socket.incoming.listen((_) {}, onDone: () => done = true);
    await tester.pump(_liveness.activeWindow + const Duration(seconds: 20));
    expect(done, isFalse);

    relay.alive = false;
    await tester.pump(const Duration(seconds: 10));
    expect(done, isTrue);
  });

  testWidgets('a streaming run sends no pings', (tester) async {
    final relay = _Relay();
    final socket = await _connectNow(tester, relay);
    socket.incoming.listen((_) {});
    for (var i = 0; i < 60; i++) {
      relay.deliver(<String, dynamic>{
        'type': 'cowork_relay',
        'payload': '{"type":"frame"}',
      });
      await tester.pump(const Duration(seconds: 1));
    }
    expect(relay.pings, 0);
    await socket.close();
  });

  testWidgets('the host comes back on a new session: the socket closes', (
    tester,
  ) async {
    final relay = _Relay();
    final socket = await _connectNow(tester, relay);
    var done = false;
    socket.incoming.listen((_) {}, onDone: () => done = true);
    // The host's old socket died with no close frame; it dialled again
    // before the relay noticed. The relay sends only this.
    relay.deliver(<String, dynamic>{
      'type': 'executor_status',
      'device_id': _host,
      'online': true,
    });
    await tester.pump();
    expect(done, isTrue);
  });

  testWidgets('the host goes offline: the socket closes and the UI knows', (
    tester,
  ) async {
    final relay = _Relay();
    final socket = await _connectNow(tester, relay);
    var done = false;
    socket.incoming.listen((_) {}, onDone: () => done = true);
    relay.deliver(<String, dynamic>{
      'type': 'executor_status',
      'device_id': _host,
      'online': false,
    });
    await tester.pump();
    expect(done, isTrue);
    expect(AgentsCloudRelaySocket.offlineHosts.value, contains(_host));
  });

  testWidgets('a dial while the host is offline waits for it, with no '
      'redials, and is ready the moment it is back', (tester) async {
    final relay = _Relay(online: false);
    AgentsCloudRelaySocket? socket;
    unawaited(_connect(relay).then((s) => socket = s));
    await tester.pump(const Duration(seconds: 1));
    expect(socket, isNull, reason: 'it waits for the host');
    expect(AgentsCloudRelaySocket.offlineHosts.value, contains(_host));

    // Half a minute offline: one socket, a presence query per second for the
    // first 10 s (a host that only dials again is back by then), then one
    // every 10 s.
    await tester.pump(const Duration(seconds: 30));
    expect(socket, isNull);
    final int queries = relay.sent
        .where((f) => f['type'] == 'cowork_presence')
        .length;
    expect(queries, inInclusiveRange(8, 13));

    // The host signs in.
    relay.online = true;
    relay.deliver(<String, dynamic>{
      'type': 'executor_status',
      'device_id': _host,
      'online': true,
    });
    await tester.pump();
    await tester.pump();
    expect(socket, isNotNull);
    expect(AgentsCloudRelaySocket.offlineHosts.value, isEmpty);
    // It did not close itself on that `online: true`: it was not ready yet.
    expect(relay.closed, isFalse);
    await socket!.close();
  });

  testWidgets('a lost `online: true` is caught by the presence query', (
    tester,
  ) async {
    final relay = _Relay(online: false);
    AgentsCloudRelaySocket? socket;
    unawaited(_connect(relay).then((s) => socket = s));
    await tester.pump(const Duration(seconds: 1));
    relay.online = true; // Back, but the delta never reached this replica.
    await tester.pump(_liveness.holdQuery + _liveness.tick);
    await tester.pump();
    expect(socket, isNotNull);
    await socket!.close();
  });

  testWidgets('the relay drops while the app waits for its host: the dial '
      'fails, so the redial starts', (tester) async {
    final relay = _Relay(online: false);
    Object? failure;
    unawaited(_connect(relay).then((_) {}, onError: (Object e) => failure = e));
    await tester.pump(const Duration(seconds: 1));
    await relay.drop();
    await tester.pump();
    expect(failure, isA<AgentsCloudRelayException>());
  });
}
