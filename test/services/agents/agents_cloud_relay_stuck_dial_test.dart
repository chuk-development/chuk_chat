// CHAT-220: after the host's relay socket died with no close frame, the
// desktop app stayed on "Connecting…" for over an hour and never dialled
// again. Two gaps on the app side:
//
//  1. The cloud dial had no time limit. A dial (or a session refresh) that got
//     no answer kept the relay client in `connecting`. The thread view does
//     not dial again while a dial is in progress, so it never dialled again.
//  2. The host came back under the same device id. The relay then sends only
//     `executor_status online: true` (never `online: false`), and the app
//     kept a socket whose host session was gone.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/agents/relay/agents_cloud_relay.dart';
import 'package:chuk_chat/features/agents/pairing/agents_device_keys.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';

const String _host = 'host-device-uuid';
const String _app = 'app-device-uuid';

/// The relay end of one socket: answers `auth` and the claim, nothing else.
class _Relay implements RelaySocket {
  final List<Map<String, dynamic>> sent = <Map<String, dynamic>>[];
  final StreamController<dynamic> _toApp =
      StreamController<dynamic>.broadcast();
  bool closed = false;

  @override
  Stream<dynamic> get incoming => _toApp.stream;

  @override
  void send(String data) {
    final Map<String, dynamic> frame = jsonDecode(data) as Map<String, dynamic>;
    sent.add(frame);
    switch (frame['type']) {
      case 'auth':
        deliver(<String, dynamic>{'type': 'auth_ok'});
      case 'cowork_pair_claim':
        deliver(<String, dynamic>{
          'type': 'executor_status',
          'device_id': _host,
          'online': true,
        });
        deliver(<String, dynamic>{
          'type': 'cowork_pair_claimed',
          'device_id': _host,
          'req_id': frame['req_id'],
        });
    }
  }

  void deliver(Map<String, dynamic> frame) {
    if (!_toApp.isClosed) _toApp.add(jsonEncode(frame));
  }

  @override
  Future<void> close() async {
    closed = true;
    if (!_toApp.isClosed) await _toApp.close();
  }
}

class _Session implements AccountSessionSource {
  _Session({this.hangRefresh = false});

  final bool hangRefresh;

  static const AccountSession _session = AccountSession(
    accessToken: 'jwt-1',
    refreshToken: 'refresh-1',
    userId: 'user-1',
  );

  @override
  AccountSession? current() => _session;

  @override
  Future<AccountSession?> refresh() => hangRefresh
      ? Completer<AccountSession?>().future
      : Future<AccountSession?>.value(_session);
}

AgentsCloudRelayAddress _reconnectAddress() => AgentsCloudRelayAddress.forHost(
  base: Uri.parse('wss://api.chuk.chat'),
  targetDeviceId: _host,
);

void main() {
  setUp(AgentsCloudRelaySocket.resetClaimCache);

  group('a dial that never answers (CHAT-220)', () {
    test(
      'the relay client leaves "connecting" and reports the link down',
      () async {
        final appKeys = await AgentsDeviceKeys.generate();
        final hostKeys = await AgentsDeviceKeys.generate();
        final client = AgentsRelayClient(
          deviceId: _app,
          signingKeyPair: appKeys,
          connector: agentsCloudRelayConnector(
            deviceId: _app,
            sessionSource: _Session(),
            // The WebSocket upgrade never gets an answer.
            inner: (_) => Completer<RelaySocket>().future,
            handshakeTimeout: const Duration(milliseconds: 100),
          ),
        );
        final pairing = AgentsStoredPairing(
          hostUrl: _reconnectAddress().toUri(),
          channelId: 'channel-1',
          channelKey: Uint8List(32),
          peerDeviceId: _host,
          peerPublicKey: await hostKeys.extractPublicKey(),
        );

        // Before the fix this future never completed: the phase stayed
        // `connecting`, which the thread view's watchdog does not redial.
        await expectLater(
          client
              .reconnect(hostUrl: pairing.hostUrl, pairing: pairing)
              .timeout(const Duration(seconds: 5)),
          throwsA(isA<TimeoutException>()),
        );
        expect(client.state.value.phase, AgentsRelayPhase.error);
        await client.dispose();
      },
    );

    test('a transport that opens after the limit is closed at once', () async {
      final slow = Completer<RelaySocket>();
      final relay = _Relay();
      await expectLater(
        AgentsCloudRelaySocket.connect(
          address: _reconnectAddress(),
          deviceId: _app,
          sessionSource: _Session(),
          inner: (_) => slow.future,
          handshakeTimeout: const Duration(milliseconds: 50),
        ),
        throwsA(isA<TimeoutException>()),
      );
      slow.complete(relay);
      await Future<void>.delayed(Duration.zero);
      expect(relay.closed, isTrue);
    });

    test('a refresh that never answers uses the current session', () async {
      final relay = _Relay();
      final socket = await AgentsCloudRelaySocket.connect(
        address: _reconnectAddress(),
        deviceId: _app,
        sessionSource: _Session(hangRefresh: true),
        inner: (_) async => relay,
        handshakeTimeout: const Duration(milliseconds: 50),
      );
      expect(relay.sent.first['type'], 'auth');
      expect(relay.sent.first['token'], 'jwt-1');
      await socket.close();
    });
  });

  group('the host comes back under the same device id (CHAT-220)', () {
    test('a reconnect socket closes on "online: true" of its host', () async {
      final relay = _Relay();
      final socket = await AgentsCloudRelaySocket.connect(
        address: _reconnectAddress(),
        deviceId: _app,
        sessionSource: _Session(),
        inner: (_) async => relay,
      );
      final done = Completer<void>();
      socket.incoming.listen((_) {}, onDone: done.complete);

      relay.deliver(<String, dynamic>{
        'type': 'executor_status',
        'device_id': 'another-host',
        'online': true,
      });
      await Future<void>.delayed(Duration.zero);
      expect(relay.closed, isFalse);

      relay.deliver(<String, dynamic>{
        'type': 'executor_status',
        'device_id': _host,
        'online': true,
      });
      await done.future.timeout(const Duration(seconds: 1));
      expect(relay.closed, isTrue);
    });

    test('a pairing socket keeps "online: true" of its claimed host', () async {
      final relay = _Relay();
      final socket = await AgentsCloudRelaySocket.connect(
        address: AgentsCloudRelayAddress(
          base: Uri.parse('wss://api.chuk.chat'),
          pairingChannel: 'k7m2p9q4w8r3t6y1u5i0o2a7s4d9f3g6h1j8k5l2z7x4c9v6b3',
        ),
        deviceId: _app,
        sessionSource: _Session(),
        inner: (_) async => relay,
      );
      expect(socket.targetDeviceId, _host);
      // A cross-replica claim can send its presence delta after the answer.
      relay.deliver(<String, dynamic>{
        'type': 'executor_status',
        'device_id': _host,
        'online': true,
      });
      await Future<void>.delayed(Duration.zero);
      expect(relay.closed, isFalse);
      await socket.close();
    });
  });
}
