// 2026-12-05: the CHAT-177 migration (`cowork_pairings.host_id`) was never
// applied in production. Every mirror read failed with "column does not
// exist", the restore took that for "offline" for ever, and a second install
// showed the cloud computer setup instead of the paired PC. These tests run
// the real Supabase client against a fake PostgREST that has the OLD table,
// and against one with the new table, and pin that both work.
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException, SupabaseClient;

import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/pairing/supabase_pairing_sync.dart';

const String _user = 'user-1';
const String _host = '8c22b750-c2ae-45ae-b725-beb17ae41c4a';

/// A `cowork_pairings` table behind PostgREST, old (one row per user, no
/// `host_id`) or new (`(user_id, host_id)` key).
class _FakePostgrest {
  _FakePostgrest({required this.migrated});

  final bool migrated;

  /// `host id -> ciphertext`. The old table keeps its row under 'legacy'.
  final Map<String, String> rows = <String, String>{};
  final List<http.Request> requests = <http.Request>[];

  http.Response _lag(String code) => http.Response(
    jsonEncode(<String, Object?>{
      'code': code,
      'message': 'column cowork_pairings.host_id does not exist',
      'details': null,
      'hint': null,
    }),
    400,
    headers: <String, String>{'content-type': 'application/json'},
  );

  Future<http.Response> handle(http.Request request) async {
    requests.add(request);
    final http.Response raw = _answer(request);
    // PostgREST's parser reads the request back off the response.
    return http.Response.bytes(
      raw.bodyBytes,
      raw.statusCode,
      headers: raw.headers,
      request: request,
    );
  }

  http.Response _answer(http.Request request) {
    final Map<String, String> q = request.url.queryParameters;
    final bool wantsHost =
        (q['select'] ?? '').contains('host_id') ||
        (q['on_conflict'] ?? '').contains('host_id') ||
        q.containsKey('host_id') ||
        request.body.contains('"host_id"');
    if (!migrated && wantsHost) {
      return _lag(request.method == 'POST' ? 'PGRST204' : '42703');
    }
    switch (request.method) {
      case 'GET':
        return http.Response(
          jsonEncode(<Map<String, String>>[
            for (final MapEntry<String, String> row in rows.entries)
              <String, String>{
                if (migrated) 'host_id': row.key,
                'ciphertext': row.value,
              },
          ]),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      case 'POST':
        final Object? body = jsonDecode(request.body);
        final Map<String, dynamic> row = body is List
            ? Map<String, dynamic>.from(body.single as Map)
            : Map<String, dynamic>.from(body! as Map);
        rows[(row['host_id'] as String?) ?? SupabasePairingSync.legacyHostId] =
            row['ciphertext'] as String;
        return http.Response('', 201);
      case 'DELETE':
        final String? host = q['host_id']?.replaceFirst('eq.', '');
        if (host == null) {
          rows.clear();
        } else {
          rows.remove(host);
        }
        return http.Response('', 204);
    }
    return http.Response('', 405);
  }
}

/// The production backend with a fixed user and a marker "encryption", so
/// the whole read path (select, decrypt, parse, re-key) runs over HTTP.
class _Cloud extends SupabaseAgentsPairingCloud {
  _Cloud(SupabaseClient client) : super(client: () => client);

  @override
  String? currentUserId() => _user;

  @override
  Future<bool> ensureKey() async => true;

  @override
  Future<String> encrypt(String plaintext) async => 'enc:$plaintext';

  @override
  Future<String> decrypt(String ciphertext) async {
    if (!ciphertext.startsWith('enc:')) throw StateError('foreign');
    return ciphertext.substring(4);
  }
}

AgentsStoredPairing _pairing() => AgentsStoredPairing(
  hostUrl: Uri.parse('wss://api.chuk.chat/v2/relay/ws?cw_device=$_host'),
  channelId: 'channel-1',
  channelKey: Uint8List.fromList(List<int>.filled(32, 7)),
  peerDeviceId: 'peer-1',
  peerPublicKey: SimplePublicKey(
    List<int>.filled(32, 9),
    type: KeyPairType.ed25519,
  ),
);

({_FakePostgrest server, SupabasePairingSync sync}) _setUp({
  required bool migrated,
}) {
  final _FakePostgrest server = _FakePostgrest(migrated: migrated);
  final SupabaseClient client = SupabaseClient(
    'http://supabase.test',
    'anon-key',
    httpClient: MockClient(server.handle),
  );
  return (server: server, sync: SupabasePairingSync(cloud: _Cloud(client)));
}

void main() {
  group('SupabaseAgentsPairingCloud.isSchemaLag', () {
    test('names the codes of a table older than the app', () {
      for (final String code in <String>['42703', 'PGRST204', '42P10']) {
        expect(
          SupabaseAgentsPairingCloud.isSchemaLag(
            PostgrestException(message: 'x', code: code),
          ),
          isTrue,
          reason: code,
        );
      }
    });

    test('is false for real failures', () {
      expect(
        SupabaseAgentsPairingCloud.isSchemaLag(
          const PostgrestException(message: 'denied', code: '42501'),
        ),
        isFalse,
      );
      expect(SupabaseAgentsPairingCloud.isSchemaLag(StateError('x')), isFalse);
    });
  });

  group('table without host_id (migration not applied)', () {
    test('the restore read still finds the computer', () async {
      final setUp = _setUp(migrated: false);
      // The row an older app wrote: no host id.
      setUp.server.rows[SupabasePairingSync.legacyHostId] =
          'enc:${jsonEncode(_pairing().toJson())}';

      final AgentsCloudPairingsRead read = await setUp.sync
          .readEncryptedPairings();

      expect(read.outcome, AgentsCloudPairingOutcome.found);
      expect(read.pairings, hasLength(1));
      expect(read.pairings.single.relayDeviceId, _host);
      // Let the background re-key finish: it must not lose the row.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(setUp.server.rows.keys, <String>[
        SupabasePairingSync.legacyHostId,
      ], reason: 'the fallback re-key overwrote the one row and kept it');
    });

    test('publishing writes the one row of the old table', () async {
      final setUp = _setUp(migrated: false);

      final bool ok = await setUp.sync.publishEncryptedPairing(_pairing());

      expect(ok, isTrue);
      expect(setUp.server.rows.keys, <String>[
        SupabasePairingSync.legacyHostId,
      ]);
      final http.Request last = setUp.server.requests.last;
      expect(last.url.queryParameters['on_conflict'], 'user_id');
    });

    test('removing one computer never deletes the whole row', () async {
      final setUp = _setUp(migrated: false);
      setUp.server.rows[SupabasePairingSync.legacyHostId] = 'enc:{}';

      await setUp.sync.clearEncryptedPairing(hostId: _host);

      expect(setUp.server.rows, isNotEmpty);
      expect(
        setUp.server.requests.where((r) => r.method == 'DELETE'),
        hasLength(1),
      );
    });
  });

  group('table with host_id (migration applied)', () {
    test('reads with one request and no fallback', () async {
      final setUp = _setUp(migrated: true);
      setUp.server.rows[_host] = 'enc:${jsonEncode(_pairing().toJson())}';

      final AgentsCloudPairingsRead read = await setUp.sync
          .readEncryptedPairings();

      expect(read.outcome, AgentsCloudPairingOutcome.found);
      expect(read.pairings.single.relayDeviceId, _host);
      expect(setUp.server.requests, hasLength(1));
    });

    test('re-keys a legacy row to its host id', () async {
      final setUp = _setUp(migrated: true);
      setUp.server.rows[SupabasePairingSync.legacyHostId] =
          'enc:${jsonEncode(_pairing().toJson())}';

      await setUp.sync.readEncryptedPairings();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(setUp.server.rows.keys, <String>[_host]);
    });

    test('publishes under (user, host)', () async {
      final setUp = _setUp(migrated: true);

      expect(await setUp.sync.publishEncryptedPairing(_pairing()), isTrue);

      expect(setUp.server.rows.keys, <String>[_host]);
      expect(setUp.server.requests, hasLength(1));
    });
  });
}
