import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart'
    show AgentsSecureKeyValueStore;
import 'package:chuk_chat/features/connectors/mcp/mcp_connection.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_service.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_store.dart';

class _MemorySecrets implements AgentsSecureKeyValueStore {
  final Map<String, String> map = <String, String>{};

  @override
  Future<String?> read(String key) async => map[key];

  @override
  Future<void> write(String key, String value) async => map[key] = value;

  @override
  Future<void> delete(String key) async => map.remove(key);
}

/// Secure storage that fails for one key, like a keyring that is locked.
class _FailingSecrets extends _MemorySecrets {
  _FailingSecrets(this.failingKey);
  final String failingKey;

  @override
  Future<String?> read(String key) async {
    if (key == failingKey) throw StateError('keyring locked');
    return super.read(key);
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    McpService.resetForTest(store: McpStore(secrets: _MemorySecrets()));
  });

  test('a tools frame fills in what the host discovered', () async {
    await McpService.store.upsert(
      const McpConnection(
        id: 'github',
        name: 'GitHub',
        url: 'https://api.githubcopilot.com/mcp/',
      ),
    );

    final applied = await McpService.applyToolsFrame(<String, dynamic>{
      'type': 'mcp_tools',
      'session_key': 's1',
      'servers': <Map<String, dynamic>>[
        {
          'id': 'github',
          'name': 'GitHub',
          'connected': true,
          'tools': [
            {'name': 'list_issues', 'description': 'Issues of a repository'},
            {'name': 'create_pull_request', 'description': ''},
          ],
        },
      ],
    });

    expect(applied, 1);
    final stored = await McpService.store.load();
    expect(stored.single.tools.map((t) => t.name), [
      'list_issues',
      'create_pull_request',
    ]);
  });

  test('a connector this device does not have is ignored', () async {
    final applied = await McpService.applyToolsFrame(<String, dynamic>{
      'servers': <Map<String, dynamic>>[
        {
          'id': 'nope',
          'name': 'Unknown',
          'tools': [
            {'name': 'x'},
          ],
        },
      ],
    });
    expect(applied, 0);
    expect(await McpService.store.load(), isEmpty);
  });

  test('the same answer twice is written once', () async {
    await McpService.store.upsert(
      const McpConnection(
        id: 'plane',
        name: 'Plane',
        url: 'https://mcp.plane.so/mcp',
      ),
    );
    final Map<String, dynamic> frame = <String, dynamic>{
      'servers': <Map<String, dynamic>>[
        {
          'id': 'plane',
          'tools': [
            {'name': 'workitem'},
          ],
        },
      ],
    };
    // The first answer is news even when the tools match what was stored: it
    // is what turns "not checked" into "checked".
    expect(await McpService.applyToolsFrame(frame), 1);
    expect(await McpService.applyToolsFrame(frame), 0);
    expect((await McpService.store.load()).single.checkedAt, isNotNull);
  });

  test(
    'an unreachable server keeps its error until it answers again',
    () async {
      await McpService.store.upsert(
        const McpConnection(id: 'canva', name: 'Canva', url: 'https://c/mcp'),
      );
      await McpService.applyToolsFrame(<String, dynamic>{
        'servers': <Map<String, dynamic>>[
          {'id': 'canva', 'connected': false, 'tools': [], 'error': '401'},
        ],
      });
      expect((await McpService.store.load()).single.lastError, '401');

      await McpService.applyToolsFrame(<String, dynamic>{
        'servers': <Map<String, dynamic>>[
          {
            'id': 'canva',
            'connected': true,
            'tools': [
              {'name': 'export-design'},
            ],
          },
        ],
      });
      final McpConnection healed = (await McpService.store.load()).single;
      expect(healed.lastError, isNull);
      expect(healed.tools.single.name, 'export-design');
    },
  );

  test('a server the host could not reach keeps no stale tools', () async {
    await McpService.store.upsert(
      const McpConnection(
        id: 'canva',
        name: 'Canva',
        url: 'https://mcp.canva.com/mcp',
        tools: <McpTool>[McpTool(name: 'export-design')],
      ),
    );
    final applied = await McpService.applyToolsFrame(<String, dynamic>{
      'servers': <Map<String, dynamic>>[
        {'id': 'canva', 'connected': false, 'tools': [], 'error': '401'},
      ],
    });
    expect(applied, 1);
    expect((await McpService.store.load()).single.tools, isEmpty);
  });

  test('a host error never keeps the connector API key', () async {
    await McpService.store.upsert(
      const McpConnection(
        id: 'svc',
        name: 'Service',
        url: 'https://svc.example/mcp',
        auth: McpAuth.apiKey,
      ),
    );
    await McpService.store.setApiCredentials('svc', <String, String>{
      'service_token': 'secret123value',
    });
    await McpService.applyToolsFrame(<String, dynamic>{
      'servers': <Map<String, dynamic>>[
        {
          'id': 'svc',
          'connected': false,
          'tools': [],
          'error':
              'GET https://svc.example/mcp?service_token=secret123value: 500',
        },
      ],
    });
    final String error = (await McpService.store.load()).single.lastError!;
    expect(error, isNot(contains('secret123value')));
    expect(error, contains('service_token=[redacted]'));
  });

  // Regression: a secure-storage read that threw while masking the host's
  // error text aborted the whole frame, so later connectors stayed stale.
  test(
    'a failed secret lookup hides the error and the frame goes on',
    () async {
      McpService.resetForTest(
        store: McpStore(secrets: _FailingSecrets(McpStore.secretKey('broken'))),
      );
      await McpService.store.upsert(
        const McpConnection(
          id: 'broken',
          name: 'Broken',
          url: 'https://broken.example.com/mcp',
        ),
      );
      await McpService.store.upsert(
        const McpConnection(
          id: 'fine',
          name: 'Fine',
          url: 'https://fine.example.com/mcp',
        ),
      );

      final applied = await McpService.applyToolsFrame(<String, dynamic>{
        'servers': <Map<String, dynamic>>[
          {
            'id': 'broken',
            'tools': [],
            'error': 'GET https://broken.example.com/mcp?token=abc failed',
          },
          {
            'id': 'fine',
            'tools': [
              {'name': 'search'},
            ],
          },
        ],
      });

      expect(applied, 2);
      final stored = await McpService.store.load();
      final broken = stored.firstWhere((c) => c.id == 'broken');
      final fine = stored.firstWhere((c) => c.id == 'fine');
      expect(broken.lastError, McpService.hiddenHostError);
      expect(fine.tools.map((t) => t.name), ['search']);
      expect(McpService.connections.value.map((c) => c.id), contains('fine'));
    },
  );
}
