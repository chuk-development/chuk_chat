import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/core/encryption/encryption_service.dart';
import 'package:chuk_chat/features/dashboard/services/dashboard_model.dart';
import 'package:chuk_chat/features/home/models/home_document.dart';
import 'package:chuk_chat/features/home/services/home_controller.dart';
import 'package:chuk_chat/features/home/services/home_store.dart';

/// docs/HOME_HTML.md §2, §3, §7: storage, versions, taps, host import.
void main() {
  final List<int> key = List<int>.generate(32, (i) => i * 7 % 256);
  late MemoryHomeRemote remote;
  late Map<String, String> kv;
  late HomeCipher cipher;

  HomeController make({String? Function()? user}) => HomeController(
    remote: remote,
    cipher: cipher,
    userId: user ?? () => 'u1',
    readKv: (k) async => kv[k],
    writeKv: (k, v) async => kv[k] = v,
    flushDelay: const Duration(milliseconds: 10),
  );

  setUp(() {
    remote = MemoryHomeRemote();
    kv = {};
    // The real envelope of a chat payload: compressed, AES-256-GCM, v "2".
    cipher = HomeCipher(
      seal: (json) => sealChatPayload(json: json, keyBytes: key, keyVersion: 1),
      open: (sealed) => openEnvelopeText(sealed, key),
      ready: () async => true,
    );
  });

  Map<String, dynamic> tracker() => {
    'op': 'set_widget',
    'id': 'pushups',
    'title': 'Push-ups',
    'html': '<b>secret-marker</b>',
    'state': {'goal': 100, 'entries': []},
  };

  test('a write is sealed: the server never sees plain text', () async {
    final HomeController c = make();
    final HomeWriteResult r = await c.applyOps([tracker()]);
    expect(r.version, 1);
    final String stored = remote.rows['u1']![1]!.ciphertext;
    expect(stored, isNot(contains('secret-marker')));
    expect(stored, isNot(contains('pushups')));
    expect(jsonDecode(stored)['v'], kCompressedEnvelopeVersion);
    final HomeDocument back = HomeDocument.decode(
      await openEnvelopeText(stored, key),
    );
    expect(back.widget('pushups')!.html, '<b>secret-marker</b>');
  });

  test(
    'each model write is a new version; old ones are pruned at 20',
    () async {
      final HomeController c = make();
      for (int i = 0; i < 25; i++) {
        await c.applyOps([
          {'op': 'set_widget', 'id': 'n', 'title': 'N $i'},
        ]);
      }
      expect(c.version, 25);
      final List<int> kept = (await c.history()).map((v) => v.version).toList();
      expect(kept.length, kHomeKeptVersions);
      expect(kept.first, 25);
      expect(kept.last, 6);
    },
  );

  test('expected_version refuses a stale write', () async {
    final HomeController c = make();
    await c.applyOps([tracker()]);
    expect(
      () => c.applyOps([
        {'op': 'remove_widget', 'id': 'pushups'},
      ], expectedVersion: 0),
      throwsA(isA<HomeValidationError>()),
    );
  });

  test('a tap shows at once, is cached, and lands in place', () async {
    final HomeController c = make();
    await c.applyOps([tracker()]);
    final Map<String, dynamic> state = {
      'goal': 100,
      'entries': [
        {'at': '2026-12-21T08:00:00Z', 'value': 10},
      ],
    };
    expect(c.setWidgetState('pushups', state), isTrue);
    expect(c.document.widget('pushups')!.state, state);
    expect(c.pendingCount, 1);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await c.flush();
    expect(c.pendingCount, 0);
    expect(c.version, 1, reason: 'a tap does not make a new version');
    final HomeDocument stored = HomeDocument.decode(
      await openEnvelopeText(remote.rows['u1']![1]!.ciphertext, key),
    );
    expect(stored.widget('pushups')!.state['entries'], hasLength(1));

    // Persists after a "reload": a new controller reads the cache first.
    final HomeController reloaded = make();
    await reloaded.ready();
    expect(reloaded.document.widget('pushups')!.state['entries'], hasLength(1));
  });

  test('a tap offline waits in the cache and goes out later', () async {
    final HomeController c = make();
    await c.applyOps([tracker()]);
    remote.offline = true;
    c.setWidgetState('pushups', {'goal': 100, 'n': 1});
    await c.flush();
    expect(c.pendingCount, 1);
    remote.offline = false;
    final HomeController restarted = make();
    await restarted.ready();
    expect(restarted.pendingCount, 1);
    await restarted.refresh();
    expect(restarted.pendingCount, 0);
    final HomeDocument stored = HomeDocument.decode(
      await openEnvelopeText(remote.rows['u1']![1]!.ciphertext, key),
    );
    expect(stored.widget('pushups')!.state['n'], 1);
  });

  test('a tap on top of a newer version from another device', () async {
    final HomeController phone = make();
    final HomeController desk = make();
    await phone.applyOps([tracker()]);
    await desk.applyOps([
      {'op': 'set_widget', 'id': 'water', 'title': 'Water'},
    ]);
    phone.setWidgetState('pushups', {'goal': 5});
    await phone.flush();
    expect(phone.version, 2);
    expect(phone.document.widget('water'), isNotNull);
    expect(phone.document.widget('pushups')!.state, {'goal': 5});
  });

  test('restore keeps the data', () async {
    final HomeController c = make();
    await c.applyOps([tracker()]);
    await c.applyOps([
      {'op': 'set_widget', 'id': 'pushups', 'html': '<i>broken</i>'},
    ]);
    c.setWidgetState('pushups', {'goal': 100, 'n': 7});
    await c.flush();
    final HomeWriteResult r = await c.restore(1);
    expect(r.version, 3);
    expect(c.document.widget('pushups')!.html, '<b>secret-marker</b>');
    expect(c.document.widget('pushups')!.state['n'], 7);
  });

  test('another user sees nothing of the first', () async {
    String uid = 'u1';
    final HomeController c = make(user: () => uid);
    await c.applyOps([tracker()]);
    uid = 'u2';
    expect(c.document.isEmpty, isTrue);
    await c.refresh();
    expect(c.document.isEmpty, isTrue);
  });

  test('the old host dashboard is imported once, then followed', () async {
    final HomeController c = make();
    final DashboardDocument host = DashboardDocument.fromJson({
      'version': 3,
      'widgets': [
        {
          'id': 'pushups',
          'type': 'tracker',
          'title': 'Push-ups',
          'by': 'Chuk',
          'updated_at': '2026-12-20T10:00:00+01:00',
          'goal': 100,
          'unit': 'reps',
          'entries': [
            {'at': '2026-12-20T08:00:00+01:00', 'value': 30},
          ],
        },
        {
          'id': 'todo',
          'type': 'checklist',
          'title': 'Todo',
          'by': 'Chuk',
          'updated_at': '2026-12-20T10:00:00+01:00',
          'items': [
            {'id': 'a', 'text': 'Milk', 'done': false},
          ],
        },
      ],
    });
    await c.importHost(host);
    expect(c.version, 1);
    final HomeWidget t = c.document.widget('pushups')!;
    expect(t.source, 'host:pushups');
    expect(t.state['entries'], hasLength(1));
    expect(t.js, contains('w.save'));
    expect(c.document.widget('todo')!.state['items'], hasLength(1));

    await c.importHost(host);
    expect(c.version, 1, reason: 'the same host copy changes nothing');

    final DashboardDocument later = DashboardDocument.fromJson({
      'version': 4,
      'widgets': [
        {
          'id': 'pushups',
          'type': 'tracker',
          'title': 'Push-ups',
          'by': 'Chuk',
          'updated_at': '2026-12-21T09:00:00+01:00',
          'goal': 100,
          'entries': [
            {'at': '2026-12-20T08:00:00+01:00', 'value': 30},
            {'at': '2026-12-21T09:00:00+01:00', 'value': 20},
          ],
        },
      ],
    });
    await c.importHost(later);
    expect(c.version, 2);
    expect(c.document.widget('pushups')!.state['entries'], hasLength(2));
    expect(c.document.widget('todo'), isNotNull, reason: 'never removed');
  });
}
