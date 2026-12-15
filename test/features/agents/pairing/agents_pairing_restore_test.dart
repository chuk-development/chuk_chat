import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/authentication/services/account_session.dart';
import 'package:chuk_chat/features/agents/pairing/agents_device_keys.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_restore.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/pairing/supabase_pairing_sync.dart';

class _MemoryStore implements AgentsSecureKeyValueStore {
  final Map<String, String> map = <String, String>{};

  @override
  Future<String?> read(String key) async => map[key];

  @override
  Future<void> write(String key, String value) async => map[key] = value;

  @override
  Future<void> delete(String key) async => map.remove(key);
}

/// The encrypted mirror, scripted. [record] is what a read returns once
/// [available] is true; before that a read answers null, which is exactly what
/// the real mirror does while the encryption key is still locked.
class _FakeMirror extends SupabasePairingSync {
  _FakeMirror(this.record);

  final AgentsStoredPairing record;
  bool available = false;
  int reads = 0;
  int publishes = 0;
  bool writable = false;

  @override
  Future<bool> publishEncryptedPairing(AgentsStoredPairing pairing) async {
    publishes++;
    return writable;
  }

  /// What a read answers while [available] is false.
  AgentsCloudPairingOutcome missing = AgentsCloudPairingOutcome.keyLocked;

  @override
  Future<AgentsCloudPairingsRead> readEncryptedPairings() async {
    reads++;
    return available
        ? AgentsCloudPairingsRead(
            AgentsCloudPairingOutcome.found,
            <AgentsStoredPairing>[record],
          )
        : AgentsCloudPairingsRead(missing);
  }

  @override
  Future<void> saveEncryptedPairing(AgentsStoredPairing pairing) async {}

  @override
  Future<void> clearEncryptedPairing({String? hostId}) async {}
}

/// The mirror of an account with several computers (CHAT-177).
class _MultiMirror extends SupabasePairingSync {
  _MultiMirror(this.records);

  final List<AgentsStoredPairing> records;
  int reads = 0;

  @override
  Future<AgentsCloudPairingsRead> readEncryptedPairings() async {
    reads++;
    return records.isEmpty
        ? const AgentsCloudPairingsRead(AgentsCloudPairingOutcome.noRecord)
        : AgentsCloudPairingsRead(
            AgentsCloudPairingOutcome.found,
            List<AgentsStoredPairing>.of(records),
          );
  }

  @override
  Future<bool> publishEncryptedPairing(AgentsStoredPairing pairing) async =>
      true;

  @override
  Future<void> saveEncryptedPairing(AgentsStoredPairing pairing) async {}

  @override
  Future<void> clearEncryptedPairing({String? hostId}) async {}
}

class _Session implements AccountSessionSource {
  AccountSession? session;

  @override
  AccountSession? current() => session;

  @override
  Future<AccountSession?> refresh() async => session;
}

void main() {
  late AgentsStoredPairing record;

  setUpAll(() async {
    final hostKey = await AgentsDeviceKeys.generate();
    record = AgentsStoredPairing(
      hostUrl: Uri.parse(
        'wss://api.chuk.chat/v2/relay/ws?cw_device=host-device-uuid',
      ),
      channelId: 'chan-1',
      channelKey: Uint8List.fromList(List<int>.generate(32, (i) => i)),
      peerDeviceId: 'host-device-uuid',
      peerPublicKey: await hostKey.extractPublicKey(),
    );
  });

  /// Sleeps for one event-loop turn instead of the real backoff, so a test
  /// measures passes rather than seconds. A zero-duration TIMER, not a bare
  /// future: a microtask-only loop starves the test's own clock and the whole
  /// test hangs.
  Future<void> noSleep(Duration _) => Future<void>.delayed(Duration.zero);

  /// Yields until [condition] holds. The supervisor makes progress on the event
  /// loop, so a fixed delay would be a race; this is the deterministic form.
  Future<void> until(bool Function() condition, {String? reason}) async {
    for (var turn = 0; turn < 5000; turn++) {
      if (condition()) return;
      await Future<void>.delayed(Duration.zero);
    }
    fail('condition never held${reason == null ? '' : ': $reason'}');
  }

  test('a device that is already paired never reads the mirror', () async {
    final backend = _MemoryStore();
    final mirror = _FakeMirror(record)..available = true;
    final store = AgentsPairingStore(backend: backend, cloudSync: mirror);
    await store.savePairing(record);

    var restored = 0;
    final supervisor = AgentsPairingRestore(
      store: store,
      sessionSource: _Session()..session = null,
      onRestored: () async => restored++,
      authChanges: const Stream<Never>.empty(),
      hasEncryptionKey: () => true,
      sleep: noSleep,
    )..start();
    addTearDown(supervisor.dispose);

    await until(() => supervisor.isSettled, reason: 'already-paired settles');

    expect(mirror.reads, 0);
    expect(restored, 0);
  });

  test(
    'retries failed upload of existing pairing and stops duplicate writes',
    () async {
      final mirror = _FakeMirror(record);
      final store = AgentsPairingStore(
        backend: _MemoryStore(),
        cloudSync: mirror,
      );
      await store.savePairing(record);
      final session = _Session()
        ..session = const AccountSession(
          accessToken: 'jwt',
          refreshToken: 'refresh',
          userId: 'user-1',
        );
      final supervisor = AgentsPairingRestore(
        store: store,
        sessionSource: session,
        onRestored: () async {},
        authChanges: const Stream<Never>.empty(),
        sleep: noSleep,
      )..start();
      addTearDown(supervisor.dispose);
      await until(() => mirror.publishes >= 3);
      mirror.writable = true;
      final previous = mirror.publishes;
      await until(() => mirror.publishes > previous);
      final successful = mirror.publishes;
      final attempts = supervisor.attempts;
      await until(() => supervisor.attempts > attempts + 3);
      expect(mirror.publishes, successful);
    },
  );

  test('keeps trying while the session and the key are still missing, then restores', () async {
    final mirror = _FakeMirror(record);
    final session = _Session();
    final store = AgentsPairingStore(
      backend: _MemoryStore(),
      cloudSync: mirror,
    );

    var hasKey = false;
    var keyLoads = 0;
    var restored = 0;

    final supervisor = AgentsPairingRestore(
      store: store,
      sessionSource: session,
      onRestored: () async => restored++,
      authChanges: const Stream<Never>.empty(),
      hasEncryptionKey: () => hasKey,
      loadEncryptionKey: () async {
        keyLoads++;
        return hasKey;
      },
      sleep: noSleep,
    )..start();
    addTearDown(supervisor.dispose);

    // No session yet: the old one-shot restore gave up here, for good.
    await until(
      () => supervisor.attempts > 3,
      reason: 'retries with no session',
    );
    expect(supervisor.isSettled, isFalse);
    expect(mirror.reads, 0, reason: 'nothing to read without an account');

    // Signed in, but the key is not unlocked: still a "not yet".
    session.session = const AccountSession(
      accessToken: 'jwt',
      refreshToken: 'refresh',
      userId: 'user-1',
    );
    await until(() => keyLoads > 0, reason: 'tries to unlock the key');
    expect(supervisor.isSettled, isFalse);
    expect(mirror.reads, 0);

    // Key unlocked, mirror answers: the device links itself.
    hasKey = true;
    mirror.available = true;
    await until(() => supervisor.isSettled, reason: 'restores once it can');

    expect(restored, 1);
    final saved = await store.loadPairing();
    expect(saved, isNotNull);
    expect(saved!.peerDeviceId, 'host-device-uuid');
    // The loopback the other machine wrote is not what this device dials.
    expect(
      saved.hostUrl,
      Uri.parse('wss://api.chuk.chat/v2/relay/ws?cw_device=host-device-uuid'),
    );
  });

  test(
    'an auth event wakes the supervisor instead of waiting out a sleep',
    () async {
      final mirror = _FakeMirror(record)..available = true;
      final session = _Session();
      final store = AgentsPairingStore(
        backend: _MemoryStore(),
        cloudSync: mirror,
      );

      var sleeping = false;
      final supervisor = AgentsPairingRestore(
        store: store,
        sessionSource: session,
        onRestored: () async {},
        authChanges: const Stream<Never>.empty(),
        hasEncryptionKey: () => true,
        // A sleep that never ends on its own: only a nudge can move this on.
        sleep: (_) {
          sleeping = true;
          return Completer<void>().future;
        },
      )..start();
      addTearDown(supervisor.dispose);

      await until(() => sleeping, reason: 'parks on the backoff');
      expect(supervisor.isSettled, isFalse);

      session.session = const AccountSession(
        accessToken: 'jwt',
        refreshToken: 'refresh',
        userId: 'user-1',
      );
      supervisor.nudge(); // what an auth event does

      await until(() => supervisor.isSettled, reason: 'the nudge resumes it');
      expect(await store.loadPairing(), isNotNull);
    },
  );

  group('restore reason', () {
    const signedIn = AccountSession(
      accessToken: 'jwt',
      refreshToken: 'refresh',
      userId: 'user-1',
    );

    AgentsPairingRestore supervise(
      AgentsPairingStore store, {
      AccountSession? session = signedIn,
      bool hasKey = true,
    }) {
      final supervisor = AgentsPairingRestore(
        store: store,
        sessionSource: _Session()..session = session,
        onRestored: () async {},
        authChanges: const Stream<Never>.empty(),
        hasEncryptionKey: () => hasKey,
        loadEncryptionKey: () async => hasKey,
        sleep: noSleep,
      )..start();
      addTearDown(supervisor.dispose);
      return supervisor;
    }

    test('starts as checking', () {
      final supervisor = AgentsPairingRestore(
        store: AgentsPairingStore(
          backend: _MemoryStore(),
          cloudSync: _FakeMirror(record),
        ),
        sessionSource: _Session(),
        onRestored: () async {},
        authChanges: const Stream<Never>.empty(),
      );
      addTearDown(supervisor.dispose);
      expect(supervisor.reason.value, AgentsPairingRestoreReason.checking);
      expect(supervisor.reason.value.mayStillRestore, isTrue);
    });

    test('no session yet is a not-yet', () async {
      final supervisor = supervise(
        AgentsPairingStore(
          backend: _MemoryStore(),
          cloudSync: _FakeMirror(record),
        ),
        session: null,
      );
      await until(() => supervisor.attempts > 1);
      expect(supervisor.reason.value, AgentsPairingRestoreReason.noSession);
      expect(supervisor.reason.value.mayStillRestore, isTrue);
    });

    test('a locked key is a not-yet', () async {
      final mirror = _FakeMirror(record);
      final supervisor = supervise(
        AgentsPairingStore(backend: _MemoryStore(), cloudSync: mirror),
        hasKey: false,
      );
      await until(() => supervisor.attempts > 1);
      expect(supervisor.reason.value, AgentsPairingRestoreReason.keyLocked);
      expect(mirror.reads, 0, reason: 'no read without the key');
    });

    final Map<AgentsCloudPairingOutcome, AgentsPairingRestoreReason>
    mapped = <AgentsCloudPairingOutcome, AgentsPairingRestoreReason>{
      AgentsCloudPairingOutcome.noRecord:
          AgentsPairingRestoreReason.noCloudRecord,
      AgentsCloudPairingOutcome.network: AgentsPairingRestoreReason.network,
      AgentsCloudPairingOutcome.decryptFailed:
          AgentsPairingRestoreReason.decryptFailed,
      AgentsCloudPairingOutcome.keyLocked: AgentsPairingRestoreReason.keyLocked,
      AgentsCloudPairingOutcome.noSession: AgentsPairingRestoreReason.noSession,
    };
    for (final MapEntry<AgentsCloudPairingOutcome, AgentsPairingRestoreReason>
        entry
        in mapped.entries) {
      test('a mirror read of ${entry.key.name} reads as ${entry.value.name}, '
          'and the supervisor keeps trying', () async {
        final mirror = _FakeMirror(record)..missing = entry.key;
        final supervisor = supervise(
          AgentsPairingStore(backend: _MemoryStore(), cloudSync: mirror),
        );
        await until(() => mirror.reads > 2, reason: 'retries the read');
        expect(supervisor.reason.value, entry.value);
        expect(supervisor.isSettled, isFalse);
      });
    }

    test('only the not-yet reasons may still restore', () {
      expect(
        <AgentsPairingRestoreReason>[
          for (final r in AgentsPairingRestoreReason.values)
            if (r.mayStillRestore) r,
        ],
        <AgentsPairingRestoreReason>[
          AgentsPairingRestoreReason.checking,
          AgentsPairingRestoreReason.noSession,
          AgentsPairingRestoreReason.keyLocked,
          AgentsPairingRestoreReason.network,
          AgentsPairingRestoreReason.localStoreFailed,
        ],
      );
    });

    test('a record with no computer to dial is noCloudRoute', () async {
      final loopback = AgentsStoredPairing(
        hostUrl: Uri.parse('ws://127.0.0.1:8787'),
        channelId: record.channelId,
        channelKey: record.channelKey,
        peerDeviceId: record.peerDeviceId,
        peerPublicKey: record.peerPublicKey,
      );
      final mirror = _FakeMirror(loopback)..available = true;
      final store = AgentsPairingStore(
        backend: _MemoryStore(),
        cloudSync: mirror,
      );
      final supervisor = supervise(store);
      await until(() => mirror.reads > 1);
      expect(supervisor.reason.value, AgentsPairingRestoreReason.noCloudRoute);
      expect(await store.loadPairing(), isNull);
    });

    test('a restored pairing reads as paired', () async {
      final mirror = _FakeMirror(record)..available = true;
      final supervisor = supervise(
        AgentsPairingStore(backend: _MemoryStore(), cloudSync: mirror),
      );
      await until(() => supervisor.isSettled);
      expect(supervisor.reason.value, AgentsPairingRestoreReason.paired);
    });

    test('an unreadable local store is a not-yet', () async {
      final supervisor = supervise(
        AgentsPairingStore(
          backend: _ThrowingStore(),
          cloudSync: _FakeMirror(record),
        ),
      );
      await until(() => supervisor.attempts > 1);
      expect(
        supervisor.reason.value,
        AgentsPairingRestoreReason.localStoreFailed,
      );
      expect(supervisor.reason.value.mayStillRestore, isTrue);
    });
  });
  group('several computers (CHAT-177)', () {
    late AgentsStoredPairing box;

    setUpAll(() async {
      final hostKey = await AgentsDeviceKeys.generate();
      box = AgentsStoredPairing(
        hostUrl: Uri.parse(
          'wss://api.chuk.chat/v2/relay/ws?cw_device=cloud-box-uuid',
        ),
        channelId: 'chan-box',
        channelKey: Uint8List.fromList(List<int>.filled(32, 7)),
        peerDeviceId: 'cowork-host',
        peerPublicKey: await hostKey.extractPublicKey(),
        kind: AgentsHostKind.cloud,
      );
    });

    _Session signedIn() => _Session()
      ..session = const AccountSession(
        accessToken: 'jwt',
        refreshToken: 'refresh',
        userId: 'user-1',
      );

    test('a fresh device restores every computer of the account', () async {
      final mirror = _MultiMirror(<AgentsStoredPairing>[record, box]);
      final store = AgentsPairingStore(
        backend: _MemoryStore(),
        cloudSync: mirror,
      );
      var restored = 0;
      final supervisor = AgentsPairingRestore(
        store: store,
        sessionSource: signedIn(),
        onRestored: () async => restored++,
        authChanges: const Stream<Never>.empty(),
        hasEncryptionKey: () => true,
        sleep: noSleep,
      )..start();
      addTearDown(supervisor.dispose);

      await until(() => supervisor.isSettled, reason: 'restore settles');

      final List<AgentsStoredPairing> list = await store.listPairings();
      expect(
        list.map((AgentsStoredPairing p) => p.hostId),
        unorderedEquals(<String>['host-device-uuid', 'cloud-box-uuid']),
      );
      expect(
        (await store.loadPairing(hostId: 'cloud-box-uuid'))!.kind,
        AgentsHostKind.cloud,
      );
      expect(restored, 1);
      expect(supervisor.reason.value, AgentsPairingRestoreReason.paired);
    });

    test(
      'a paired device picks up a computer another device added, no remount',
      () async {
        final mirror = _MultiMirror(<AgentsStoredPairing>[record]);
        final store = AgentsPairingStore(
          backend: _MemoryStore(),
          cloudSync: mirror,
        );
        await store.savePairing(record);
        var restored = 0;
        final supervisor = AgentsPairingRestore(
          store: store,
          sessionSource: signedIn(),
          onRestored: () async => restored++,
          authChanges: const Stream<Never>.empty(),
          hasEncryptionKey: () => true,
          sleep: noSleep,
          cloudMergeEvery: Duration.zero,
        )..start();
        addTearDown(supervisor.dispose);
        await until(() => mirror.reads >= 1, reason: 'first merge');

        // The cloud box was paired on the phone.
        mirror.records.add(box);
        final int seen = mirror.reads;
        await until(() => mirror.reads > seen + 1, reason: 'next merge');

        final List<AgentsStoredPairing> list = await store.listPairings();
        expect(list.map((AgentsStoredPairing p) => p.hostId), <String>[
          'host-device-uuid',
          'cloud-box-uuid',
        ]);
        // The view stays on its computer; the box gets a secondary link.
        expect(restored, 0);
      },
    );

    test('a paired device reads the mirror only every so often', () async {
      final mirror = _MultiMirror(<AgentsStoredPairing>[record]);
      final store = AgentsPairingStore(
        backend: _MemoryStore(),
        cloudSync: mirror,
      );
      await store.savePairing(record);
      final supervisor = AgentsPairingRestore(
        store: store,
        sessionSource: signedIn(),
        onRestored: () async {},
        authChanges: const Stream<Never>.empty(),
        hasEncryptionKey: () => true,
        sleep: noSleep,
      )..start();
      addTearDown(supervisor.dispose);

      final int attempts = supervisor.attempts;
      await until(() => supervisor.attempts > attempts + 5);
      expect(mirror.reads, 1);

      // A nudge (resume, sign-in) reads it at once.
      supervisor.nudge();
      await until(() => mirror.reads == 2, reason: 'nudge merges');
    });
  });
}

class _ThrowingStore implements AgentsSecureKeyValueStore {
  @override
  Future<String?> read(String key) async => throw StateError('locked');

  @override
  Future<void> write(String key, String value) async =>
      throw StateError('locked');

  @override
  Future<void> delete(String key) async => throw StateError('locked');
}
