// CHAT-261: the Cloud Computer ran a host from before the shared read records
// (#117). The app sent it `thread_reads_get` anyway; the host refused it with
// an `error` frame ("unknown payload type: 'thread_reads_get'") that named no
// thread, and the open chat drew that refusal as its error until the real
// answer replaced it.
//
// Now the read-record frames go only to a host that names `thread_reads` in
// its `host_route`, and a typed refusal (`code: unsupported_type`) is never a
// run error.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/pairing/agents_device_keys.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';

import '../../features/agents/relay/agents_relay_client_test.dart'
    show FakeExecutorHost, FakeRelaySocket;

void main() {
  const int ts = 1723478400000;
  int clock() => ts;

  final Duration defaultGate = AgentsRelayClient.provisionGateTimeout;
  setUpAll(() {
    AgentsRelayClient.provisionGateTimeout = const Duration(milliseconds: 50);
  });
  tearDownAll(() => AgentsRelayClient.provisionGateTimeout = defaultGate);
  tearDown(() {
    AgentsRelayClient.resetCapabilitiesByHost();
    AgentsRelayClient.hostCapabilities.value = const <String>{};
  });

  Future<(AgentsRelayClient, FakeExecutorHost)> paired() async {
    final socket = FakeRelaySocket();
    final host = FakeExecutorHost(
      socket: socket,
      deviceId: 'host-laptop-1',
      channelId: 'chan1234',
      digits: '428913',
      signingKeyPair: await AgentsDeviceKeys.generate(),
      nowMs: clock,
    );
    await host.start();
    final client = AgentsRelayClient(
      deviceId: 'app-desktop-1',
      signingKeyPair: await AgentsDeviceKeys.generate(),
      connector: (_) async => socket,
      nowMs: clock,
    );
    await client.connect(
      hostUrl: Uri.parse('ws://127.0.0.1:8787'),
      pairingCode: 'chan1234-428913',
    );
    await host.paired.future;
    return (client, host);
  }

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> route(FakeExecutorHost host, List<String> capabilities) =>
      host.emit(<String, dynamic>{
        'type': 'host_route',
        'url': 'wss://api.chuk.chat/v2/relay/ws?cw_device=box-uuid',
        'capabilities': capabilities,
      });

  List<String> readFrames(FakeExecutorHost host) => <String>[
    for (final Map<String, dynamic> p in host.received)
      if ((p['type'] as String).startsWith('thread_')) p['type'] as String,
  ];

  test(
    'a host without thread_reads never gets the read-record frames',
    () async {
      final (client, host) = await paired();
      await route(host, <String>['agent_delete', 'host_peers']);
      await settle();
      await client.requestThreadReads();
      await client.sendThreadRead('thread-1', source: 'open');
      await client.sendThreadUnread('thread-1');
      await settle();
      expect(readFrames(host), isEmpty);
      await client.dispose();
    },
  );

  test('a host with thread_reads gets them', () async {
    final (client, host) = await paired();
    await route(host, <String>[AgentsRelayClient.threadReadsCapability]);
    await settle();
    await client.requestThreadReads();
    await client.sendThreadRead('thread-1', source: 'open');
    await client.sendThreadUnread('thread-1');
    await settle();
    expect(readFrames(host), <String>[
      'thread_reads_get',
      'thread_read',
      'thread_unread',
    ]);
    await client.dispose();
  });

  test('a request before the host_route waits for it, and goes out only if '
      'the host names thread_reads', () async {
    final (client, host) = await paired();
    await client.requestThreadReads();
    await settle();
    expect(readFrames(host), isEmpty);
    await route(host, <String>[AgentsRelayClient.threadReadsCapability]);
    await settle();
    expect(readFrames(host), <String>['thread_reads_get']);

    final (old, oldHost) = await paired();
    await old.requestThreadReads();
    await settle();
    await route(oldHost, <String>['agent_delete']);
    await settle();
    expect(readFrames(oldHost), isEmpty);
    await client.dispose();
    await old.dispose();
  });

  test('an unsupported_type refusal is not a run error', () async {
    final (client, host) = await paired();
    final List<AgentsRelayInbound> events = <AgentsRelayInbound>[];
    final StreamSubscription<AgentsRelayInbound> sub = client.inbound.listen(
      events.add,
    );
    await host.emit(<String, dynamic>{
      'type': 'error',
      'code': AgentsRelayClient.unsupportedTypeCode,
      'request_type': 'thread_reads_get',
      'message': "unknown payload type: 'thread_reads_get'",
    });
    // A real run error still is one.
    await host.emit(<String, dynamic>{
      'type': 'error',
      'session_key': 'thread-1',
      'message': 'model failed',
    });
    await settle();
    final List<AgentsRelayRunError> errors = events
        .whereType<AgentsRelayRunError>()
        .toList();
    expect(errors, hasLength(1));
    expect(errors.single.message, 'model failed');
    expect(errors.single.sessionKey, 'thread-1');
    await sub.cancel();
    await client.dispose();
  });
}
