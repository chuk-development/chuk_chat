// CHAT-444: a reconnect costs its network round trips and nothing else.
//
// The real relay client runs against a relay and a host with the latencies of
// an ordinary phone link, on a fake clock (testWidgets time). Every fixed wait
// that comes back into the path makes one of these budgets fail.
//
//   dial        DNS + TCP + TLS + WebSocket upgrade = 4 round trips
//   one flight  sign-in + controller_resume, answered by the host's challenge
//   one flight  controller_proof, answered by the host's controller_ready
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/pairing/agents_device_keys.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/relay/agents_cloud_relay.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_warm_transport.dart';
import 'package:chuk_chat/features/authentication/services/account_session.dart';

const String _host = 'host-device-uuid';
const String _app = 'app-device-uuid';
const String _channel = 'cowork00deadbeef';

/// App to relay and back.
const Duration _rtt = Duration(milliseconds: 60);

/// Relay to host and back, with the host's own work.
const Duration _hostHop = Duration(milliseconds: 40);
final Duration _dial = _rtt * 4;
final Duration _flight = _rtt + _hostHop;

/// The bar of the task: from app resume, or a cold start with a valid session,
/// to `paired`.
const Duration _bar = Duration(milliseconds: 500);

/// The relay, and the paired host behind it.
class _World {
  _World(this.hostKeys);

  final SimpleKeyPair hostKeys;
  final Uint8List channelKey = Uint8List.fromList(List<int>.filled(32, 7));

  /// What the relay's presence says about the host.
  bool online = true;

  /// Whether a frame for the host is delivered. Follows [online] unless set.
  bool? routes;

  /// The host signs its challenge with a key the app does not trust.
  SimpleKeyPair? impostor;

  int dials = 0;
  Duration dialTime = _dial;
  final List<_Line> lines = <_Line>[];

  Uri get url => AgentsCloudRelayAddress.forHost(
    base: Uri.parse('wss://api.chuk.chat'),
    targetDeviceId: _host,
  ).toUri();

  Future<RelaySocket> open(Uri _) async {
    dials++;
    await Future<void>.delayed(dialTime);
    final _Line line = _Line(this);
    lines.add(line);
    return line;
  }

  Future<AgentsStoredPairing> pairing() async => AgentsStoredPairing(
    hostUrl: url,
    channelId: _channel,
    channelKey: channelKey,
    peerDeviceId: _host,
    peerPublicKey: await hostKeys.extractPublicKey(),
  );
}

/// One socket. Frames keep their order in both directions.
class _Line implements RelaySocket {
  _Line(this.world);

  final _World world;
  final List<Map<String, dynamic>> received = <Map<String, dynamic>>[];
  final StreamController<dynamic> _toApp = StreamController<dynamic>();
  bool closed = false;

  /// False: a half-open socket, the bytes go nowhere.
  bool alive = true;
  List<int>? _transcript;

  int resumes() => received
      .where((Map<String, dynamic> f) => f['type'] == 'controller_resume')
      .length;

  @override
  Stream<dynamic> get incoming => _toApp.stream;

  void toApp(Map<String, dynamic> frame, {Duration after = Duration.zero}) {
    Timer(after + _rtt ~/ 2, () {
      if (alive && !_toApp.isClosed) _toApp.add(jsonEncode(frame));
    });
  }

  @override
  void send(String data) => Timer(_rtt ~/ 2, () {
    if (alive && !closed) _onRelay(jsonDecode(data) as Map<String, dynamic>);
  });

  Map<String, dynamic> _presence() => <String, dynamic>{
    'type': 'cowork_presence',
    'executors': <Map<String, dynamic>>[
      if (world.online) <String, dynamic>{'device_id': _host, 'online': true},
    ],
  };

  void _onRelay(Map<String, dynamic> frame) {
    switch (frame['type']) {
      case 'auth':
        received.add(frame);
        toApp(<String, dynamic>{'type': 'auth_ok'});
        toApp(_presence());
      case 'ping':
        toApp(<String, dynamic>{'type': 'pong'});
      case 'cowork_presence':
        toApp(_presence());
      case 'cowork_pair_claim':
        toApp(<String, dynamic>{
          'type': 'cowork_pair_error',
          'code': 'pairing_channel_unknown',
          'req_id': frame['req_id'],
        });
      case 'cowork_relay':
        final Map<String, dynamic> payload =
            jsonDecode(frame['payload'] as String) as Map<String, dynamic>;
        received.add(payload);
        if (!(world.routes ?? world.online)) {
          toApp(<String, dynamic>{
            'type': 'cowork_error',
            'code': 'executor_offline',
            'target_device_id': frame['target_device_id'],
            'req_id': frame['req_id'],
          });
          return;
        }
        unawaited(_onHost(payload));
    }
  }

  void _fromHost(Map<String, dynamic> payload) => toApp(<String, dynamic>{
    'req_id': 'h',
    'type': 'cowork_relay',
    'from_device_id': _host,
    'payload': jsonEncode(payload),
  }, after: _hostHop);

  Future<List<int>> _mac(List<int> key, String label) async =>
      (await Hmac.sha256().calculateMac(<int>[
        ...utf8.encode(label),
        ..._transcript!,
      ], secretKey: SecretKey(key))).bytes;

  Future<void> _onHost(Map<String, dynamic> message) async {
    switch (message['type']) {
      case 'controller_resume':
        final String nonce = base64Encode(List<int>.filled(32, 42));
        _transcript = utf8.encode(
          jsonEncode(<Object?>[
            message['channel'],
            message['device_id'],
            message['public_key'],
            message['client_nonce'],
            nonce,
          ]),
        );
        final Signature signature = await Ed25519().sign(<int>[
          ...utf8.encode('cowork/controller/host/'),
          ..._transcript!,
        ], keyPair: world.impostor ?? world.hostKeys);
        _fromHost(<String, dynamic>{
          'type': 'controller_challenge',
          'device_id': message['device_id'],
          'client_nonce': message['client_nonce'],
          'host_nonce': nonce,
          'connection': 'c1',
          'signature': base64Encode(signature.bytes),
        });
      case 'controller_proof':
        final List<int> traffic = await _mac(
          world.channelKey,
          'cowork/controller/traffic/',
        );
        _fromHost(<String, dynamic>{
          'type': 'controller_ready',
          'connection': 'c1',
          'proof': base64Encode(
            await _mac(traffic, 'cowork/controller/ready/'),
          ),
        });
    }
  }

  @override
  Future<void> close() async {
    closed = true;
    if (!_toApp.isClosed) unawaited(_toApp.close());
  }
}

class _Session implements AccountSessionSource {
  _Session({this.refreshTime = Duration.zero});

  final Duration refreshTime;
  static const AccountSession _session = AccountSession(
    accessToken: 'jwt-1',
    refreshToken: 'refresh-1',
    userId: 'user-1',
  );

  @override
  AccountSession? current() => _session;

  @override
  Future<AccountSession?> refresh() async {
    if (refreshTime > Duration.zero) await Future<void>.delayed(refreshTime);
    return _session;
  }
}

/// A clock a test can move without its timers, the way a suspension does.
class _Wall {
  DateTime now = DateTime.utc(2027);
}

void main() {
  late _World world;
  late SimpleKeyPair appKeys;
  late AgentsStoredPairing pairing;

  setUp(() async {
    AgentsCloudRelaySocket.resetClaimCache();
    appKeys = await AgentsDeviceKeys.generate();
    world = _World(await AgentsDeviceKeys.generate());
    pairing = await world.pairing();
  });
  tearDown(AgentsCloudRelaySocket.resetClaimCache);

  AgentsRelayClient client({
    AccountSessionSource? session,
    bool oneFlight = true,
  }) {
    final AccountSessionSource source = session ?? _Session();
    return AgentsRelayClient(
      deviceId: _app,
      signingKeyPair: appKeys,
      connector: agentsCloudRelayConnector(
        deviceId: _app,
        sessionSource: source,
        inner: world.open,
      ),
      flightConnector: oneFlight
          ? agentsCloudRelayFlightConnector(
              deviceId: _app,
              sessionSource: source,
              inner: world.open,
            )
          : null,
    );
  }

  /// Reconnects [c] and returns the time to `paired`, in steps of 5 ms.
  Future<Duration> timeToPaired(
    WidgetTester tester,
    AgentsRelayClient c, {
    Duration limit = const Duration(seconds: 5),
  }) async {
    unawaited(
      c
          .reconnect(hostUrl: pairing.hostUrl, pairing: pairing)
          .catchError((Object _) {}),
    );
    Duration spent = Duration.zero;
    const Duration step = Duration(milliseconds: 5);
    while (!c.state.value.isPaired && spent < limit) {
      await tester.pump(step);
      spent += step;
    }
    return spent;
  }

  Future<void> finish(WidgetTester tester, AgentsRelayClient c) async {
    unawaited(c.dispose());
    // Several turns: the dispose chain needs the real event loop between its
    // steps, and its last step starts the 5 s close limit.
    for (int i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(seconds: 3));
    }
  }

  testWidgets('a reconnect is one dial and two flights, under the bar', (
    tester,
  ) async {
    final AgentsRelayClient c = client();
    final Duration spent = await timeToPaired(tester, c);
    expect(c.state.value.isPaired, isTrue);
    // 25 ms: the pump steps, not the code.
    expect(
      spent,
      lessThanOrEqualTo(
        _dial + _flight * 2 + const Duration(milliseconds: 25),
      ),
    );
    expect(spent, lessThan(_bar));
    expect(world.dials, 1);
    // The resume rode with the sign-in and was not sent a second time.
    expect(
      world.lines.single.received.take(2).map((f) => f['type']),
      <String>['auth', 'controller_resume'],
    );
    expect(world.lines.single.resumes(), 1);
    await finish(tester, c);
  });

  testWidgets('a transport opened at app start leaves only the two flights', (
    tester,
  ) async {
    AgentsWarmTransport.prepare(
      Uri.parse('wss://api.chuk.chat/v2/relay/ws'),
      _host,
      inner: world.open,
    );
    await tester.pump(_dial); // Supabase, the local chats, the first frame.
    final AgentsRelayClient c = client();
    final Duration spent = await timeToPaired(tester, c);
    expect(
      spent,
      lessThanOrEqualTo(_flight * 2 + const Duration(milliseconds: 25)),
    );
    expect(world.dials, 1, reason: 'the parked transport was used');
    await finish(tester, c);
  });

  testWidgets('a warm transport that died is replaced, and one nobody takes '
      'is closed', (tester) async {
    final Uri uri = Uri.parse('wss://api.chuk.chat/v2/relay/ws');
    AgentsWarmTransport.prepare(uri, _host, inner: world.open);
    await tester.pump(_dial);
    await tester.pump();
    await world.lines.single.close();
    await tester.pump();
    final AgentsRelayClient c = client();
    await timeToPaired(tester, c);
    expect(c.state.value.isPaired, isTrue);
    expect(world.dials, 2);
    await finish(tester, c);

    AgentsWarmTransport.prepare(uri, _host, inner: world.open);
    await tester.pump(_dial);
    await tester.pump(AgentsWarmTransport.keep);
    await tester.pump();
    expect(world.lines.last.closed, isTrue);
  });

  testWidgets('a warm transport is for its own computer only', (tester) async {
    final Uri uri = Uri.parse('wss://api.chuk.chat/v2/relay/ws');
    AgentsWarmTransport.prepare(uri, _host, inner: world.open);
    await tester.pump(_dial);
    expect(AgentsWarmTransport.take(uri, 'another-host'), isNull);
    final RelaySocket? socket = await AgentsWarmTransport.take(uri, _host);
    expect(socket, isNotNull);
    await socket!.close();
  });

  testWidgets('a suspension in the middle of the handshake ends the dial, a '
      'slow sign-in does not', (tester) async {
    Future<(List<Object>, List<AgentsCloudRelaySocket>)> stuck(
      _Wall wall,
    ) async {
      final List<Object> errors = <Object>[];
      final List<AgentsCloudRelaySocket> sockets = <AgentsCloudRelaySocket>[];
      unawaited(
        AgentsCloudRelaySocket.connect(
          address: AgentsCloudRelayAddress.tryParse(world.url)!,
          deviceId: _app,
          sessionSource: _Session(),
          inner: (Uri u) async {
            final RelaySocket line = await world.open(u);
            (line as _Line).alive = false; // No answer to the sign-in.
            return line;
          },
          now: () => wall.now,
        ).then(sockets.add, onError: errors.add),
      );
      await tester.pump(_dial);
      await tester.pump(const Duration(seconds: 10));
      return (errors, sockets);
    }

    final _Wall wall = _Wall();
    final (List<Object> errors, List<AgentsCloudRelaySocket> sockets) =
        await stuck(wall);
    expect(errors, isEmpty, reason: 'ten seconds are within the limit');
    wall.now = wall.now.add(const Duration(minutes: 2));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(errors.single, isA<AgentsCloudRelayException>());
    expect(sockets, isEmpty);
  });

  testWidgets('a session refresh runs beside the dial, not before it', (
    tester,
  ) async {
    const Duration refresh = Duration(milliseconds: 300);
    final AgentsRelayClient c = client(session: _Session(refreshTime: refresh));
    final Duration spent = await timeToPaired(tester, c);
    expect(
      spent,
      lessThanOrEqualTo(refresh + _flight * 2 + const Duration(milliseconds: 25)),
    );
    await finish(tester, c);
  });

  testWidgets('a lost first dial costs the hedge, not the whole limit', (
    tester,
  ) async {
    int calls = 0;
    final AccountSessionSource source = _Session();
    Future<RelaySocket> open(Uri uri) =>
        ++calls == 1 ? Completer<RelaySocket>().future : world.open(uri);
    final AgentsRelayClient c = AgentsRelayClient(
      deviceId: _app,
      signingKeyPair: appKeys,
      flightConnector: agentsCloudRelayFlightConnector(
        deviceId: _app,
        sessionSource: source,
        inner: open,
      ),
    );
    final Duration spent = await timeToPaired(tester, c);
    expect(
      spent,
      lessThanOrEqualTo(
        AgentsCloudRelaySocket.kDialHedge +
            _dial +
            _flight * 2 +
            const Duration(milliseconds: 25),
      ),
    );
    await finish(tester, c);
  });

  testWidgets('a client with no flight connector speaks the old order', (
    tester,
  ) async {
    final AgentsRelayClient c = client(oneFlight: false);
    final Duration spent = await timeToPaired(tester, c);
    expect(c.state.value.isPaired, isTrue);
    expect(spent, greaterThan(_dial + _flight * 2 + _rtt ~/ 2));
    expect(world.lines.single.resumes(), 1);
    await finish(tester, c);
  });

  testWidgets('a host that was offline gets the resume again when it is back', (
    tester,
  ) async {
    world.online = false;
    final AgentsRelayClient c = client();
    await timeToPaired(tester, c, limit: const Duration(seconds: 2));
    expect(c.state.value.isPaired, isFalse);
    expect(world.lines.single.closed, isFalse, reason: 'it waits');
    expect(AgentsCloudRelaySocket.offlineHosts.value, contains(_host));

    // It is back, and the relay's delta was lost: the next question finds it.
    world.online = true;
    await tester.pump(const Duration(milliseconds: 1500) + _flight * 2);
    await tester.pump(_flight);
    expect(c.state.value.isPaired, isTrue);
    expect(world.dials, 1, reason: 'the same socket');
    expect(world.lines.single.resumes(), 2);
    expect(AgentsCloudRelaySocket.offlineHosts.value, isEmpty);
    await finish(tester, c);
  });

  testWidgets('a presence that misses an online host does not hold the app', (
    tester,
  ) async {
    // The peer replica did not answer in time, but the route to it works.
    world
      ..online = false
      ..routes = true;
    final AgentsRelayClient c = client();
    final Duration spent = await timeToPaired(tester, c);
    expect(c.state.value.isPaired, isTrue);
    expect(spent, lessThan(const Duration(seconds: 1)));
    await finish(tester, c);
  });

  testWidgets('one flight trusts nobody more: a host with another key is '
      'refused', (tester) async {
    world.impostor = await AgentsDeviceKeys.generate();
    final AgentsRelayClient c = client();
    await timeToPaired(tester, c, limit: const Duration(seconds: 2));
    expect(c.state.value.isPaired, isFalse);
    expect(
      world.lines.single.received.map((f) => f['type']),
      isNot(contains('controller_proof')),
      reason: 'the proof is for the host with the trusted key only',
    );
    await finish(tester, c);
  });

  group('after a suspension', () {
    Future<(AgentsCloudRelaySocket, _Wall, List<bool>)> connected(
      WidgetTester tester,
    ) async {
      final _Wall wall = _Wall();
      AgentsCloudRelaySocket? socket;
      unawaited(
        AgentsCloudRelaySocket.connect(
          address: AgentsCloudRelayAddress.tryParse(world.url)!,
          deviceId: _app,
          sessionSource: _Session(),
          inner: world.open,
          now: () => wall.now,
        ).then((AgentsCloudRelaySocket s) => socket = s),
      );
      for (int i = 0; i < 200 && socket == null; i++) {
        await tester.pump(const Duration(milliseconds: 5));
      }
      final List<bool> done = <bool>[];
      socket!.incoming.listen((_) {}, onDone: () => done.add(true));
      return (socket!, wall, done);
    }

    testWidgets('a socket the relay has given up closes on the first tick', (
      tester,
    ) async {
      final (AgentsCloudRelaySocket socket, _Wall wall, List<bool> done) =
          await connected(tester);
      wall.now = wall.now.add(const Duration(minutes: 10));
      expect(await socket.probe(const Duration(seconds: 1)), isFalse);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(done, <bool>[true]);
    });

    testWidgets('a dead socket after a short suspension closes in 1.5 s', (
      tester,
    ) async {
      final (_, _Wall wall, List<bool> done) = await connected(tester);
      world.lines.single.alive = false;
      wall.now = wall.now.add(const Duration(seconds: 20));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(done, <bool>[true]);
    });

    testWidgets('a socket that still answers stays', (tester) async {
      final (AgentsCloudRelaySocket socket, _Wall wall, List<bool> done) =
          await connected(tester);
      wall.now = wall.now.add(const Duration(seconds: 20));
      await tester.pump(const Duration(seconds: 3));
      expect(done, isEmpty);
      await socket.close();
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
