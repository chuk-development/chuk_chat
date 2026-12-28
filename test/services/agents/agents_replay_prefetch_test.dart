// CHAT-444: the news of the other threads comes in the background, as deltas,
// one thread after the other and after the thread on screen.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/relay/agents_replay_loader.dart';
import 'package:chuk_chat/features/agents/relay/agents_replay_prefetch.dart';
import 'package:chuk_chat/features/agents/storage/agents_run_ledger.dart';
import 'package:chuk_chat/features/chat/storage/chat_origin.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';

import '../../support/fake_relay_controller.dart';

class _MemoryStore implements AgentsSecureKeyValueStore {
  final Map<String, String> values = <String, String>{};
  int reads = 0;

  @override
  Future<String?> read(String key) async {
    reads++;
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

void main() {
  ChatOrigin.agentsEnabled = true;
  TestWidgetsFlutterBinding.ensureInitialized();
  final AgentsReplayLoader loader = AgentsReplayLoader.instance;
  late FakeRelayController controller;
  late AgentsReplayPrefetch prefetch;
  late DateTime now;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      kReplayRepeatRepairKey: true,
      kReplayFileRepairKey: true,
      for (final (String key, int cursor) in <(String, int)>[
        ('open', 5),
        ('a', 10),
        ('b', 20),
      ]) ...<String, Object>{
        '$kReplayCursorPrefix$key': cursor,
        '$kReplayTimestampCursorPrefix$key': true,
        '$kReplayRunMetaCursorPrefix$key': true,
      },
    });
    loader.reset();
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    await ChatStorageService.reset();
    await loader.load();
    controller = FakeRelayController()
      ..set(const AgentsRelayState(phase: AgentsRelayPhase.paired));
    AgentsRelayLink.instance.bind(controller);
    loader.attach();
    now = DateTime.utc(2027);
    prefetch = AgentsReplayPrefetch(now: () => now);
    for (final String key in <String>['open', 'a', 'b']) {
      await ChatStorageService.saveChat(<Map<String, dynamic>>[
        <String, dynamic>{'sender': 'user', 'text': 'old $key'},
      ], chatId: key);
    }
  });

  tearDown(() async {
    prefetch.dispose();
    loader.reset();
    AgentsRelayLink.instance.reset();
    AgentsRunLedger.instance.reset();
    await ChatStorageService.reset();
  });

  Future<void> drain() async {
    for (int i = 0; i < 12; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// The host's answer for [key]: [text] when there is news.
  Future<void> answer(String key, {String? text, int mid = 99}) async {
    controller.emit(AgentsRelayRunState(sessionKey: key, state: 'idle'));
    if (text != null) {
      controller.emit(AgentsRelayDelta(text, replay: true, mid: mid));
    }
    controller.emit(const AgentsRelayDone(reason: 'replay', replay: true));
    await drain();
  }

  void run({String onScreen = ''}) => prefetch.run(
    controller,
    threads: <String>['open', 'a', 'never-opened', 'b'],
    onScreen: onScreen,
  );

  test('one delta at a time, only for threads with a cursor', () async {
    run();
    await drain();
    expect(controller.replayRequests, <(String, int)>[('open', 5)]);
    await answer('open');
    expect(controller.replayRequests.last, ('a', 10));
    await answer('a', text: 'news for a');
    expect(controller.replayRequests.last, ('b', 20));
    await answer('b');
    expect(controller.replayRequests, hasLength(3));

    final rows = ChatStorageService.getChatById('a')!.messagesOrNull!;
    expect(rows.map((m) => m.text), <String>['old a', 'news for a']);
  });

  test('the thread on screen goes first and is not asked for twice', () async {
    loader.expect('open', afterId: 5); // The view's own request.
    run(onScreen: 'open');
    await drain();
    expect(controller.replayRequests, isEmpty);
    await answer('open');
    expect(controller.replayRequests, <(String, int)>[('a', 10)]);
  });

  test('a second notification on the same link starts no second round, a '
      'later resume does', () async {
    run();
    await drain();
    await answer('open');
    await answer('a');
    await answer('b');
    run();
    await drain();
    expect(controller.replayRequests, hasLength(3));
    now = now.add(AgentsReplayPrefetch.minGap);
    run();
    await drain();
    expect(controller.replayRequests, hasLength(4));
  });

  test('a link that goes away ends the round and leaves no request open',
      () async {
    run();
    await drain();
    expect(loader.isExpecting('open'), isTrue);
    controller.set(const AgentsRelayState(phase: AgentsRelayPhase.closed));
    prefetch.dispose();
    expect(loader.isExpecting('open'), isFalse);
    expect(prefetch.waiting, isEmpty);
  });

  test('a thread with a run in flight here is left to its stream', () async {
    AgentsRunLedger.instance.begin('a');
    run(onScreen: 'open');
    await drain();
    expect(controller.replayRequests, <(String, int)>[('b', 20)]);
  });

  test('the device identity is read once, also by two first callers', () async {
    final _MemoryStore backend = _MemoryStore();
    final List<AgentsDeviceIdentity> both =
        await Future.wait<AgentsDeviceIdentity>(<Future<AgentsDeviceIdentity>>[
          AgentsPairingStore(backend: backend).loadOrCreateIdentity(),
          AgentsPairingStore(backend: backend).loadOrCreateIdentity(),
        ]);
    expect(both.first.deviceId, both.last.deviceId);
    final int reads = backend.reads;
    await AgentsPairingStore(backend: backend).loadOrCreateIdentity();
    expect(backend.reads, reads);
  });
}
