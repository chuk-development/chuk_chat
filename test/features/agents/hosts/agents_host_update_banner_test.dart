// CHAT-263: "Update for your computer available" and its one button.
//
// The banner reads what the host said in `host_route.host_release` /
// `host_update_status`, and the button sends exactly
// `{"type": "host_update", "action": "install"}`: no version, no URL.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/pairing/agents_host_update.dart';
import 'package:chuk_chat/features/agents/hosts/agents_host_update_banner.dart';

import '../../../support/test_app.dart';

Map<String, dynamic> _route({
  required String version,
  String? latest,
  bool available = false,
  String state = 'available',
  String policy = 'auto',
  bool managed = false,
  bool capable = true,
}) => <String, dynamic>{
  'type': 'host_route',
  'url': 'wss://api.chuk.chat/v2/relay/ws?cw_device=d1',
  'capabilities': <String>[if (capable) 'host_update', 'thread_reads'],
  'host_release': <String, dynamic>{
    'version': version,
    'git_sha': 'a' * 40,
    'latest': latest,
    'update_available': available,
    'policy': policy,
    'managed': managed,
    'state': state,
  },
};

Widget _app(AgentsHostUpdates updates) => testApp(
  Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: AgentsHostUpdateBanner(updates: updates),
    ),
  ),
);

void main() {
  late List<Map<String, dynamic>> sent;
  late AgentsHostUpdates updates;

  setUp(() {
    sent = <Map<String, dynamic>>[];
    updates = AgentsHostUpdates(
      send: (Map<String, dynamic> p) async {
        sent.add(p);
      },
    );
  });

  testWidgets('hidden while the host is up to date or cannot update', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_app(updates));
    expect(find.byKey(AgentsHostUpdateBanner.bannerKey), findsNothing);

    updates.ingest(
      _route(version: '1.2.0', latest: '1.2.0', state: 'up_to_date'),
    );
    await tester.pump();
    expect(find.byKey(AgentsHostUpdateBanner.bannerKey), findsNothing);

    // A host without the capability cannot take the frame: no banner.
    updates.ingest(
      _route(
        version: '1.0.0',
        latest: '1.2.0',
        available: true,
        capable: false,
      ),
    );
    await tester.pump();
    expect(find.byKey(AgentsHostUpdateBanner.bannerKey), findsNothing);
  });

  testWidgets('a newer signed release shows the banner, the button sends '
      'only the install action', (WidgetTester tester) async {
    await tester.pumpWidget(_app(updates));
    updates.ingest(
      _route(version: '1.0.0', latest: '1.2.0', available: true, policy: 'ask'),
    );
    await tester.pump();

    expect(find.text('Update for your computer available'), findsOneWidget);
    expect(find.textContaining('1.2.0'), findsOneWidget);
    await tester.tap(find.byKey(AgentsHostUpdateBanner.buttonKey));
    await tester.pump();

    expect(sent, <Map<String, dynamic>>[
      <String, dynamic>{'type': 'host_update', 'action': 'install'},
    ]);
    // While the host has not answered, the button is gone.
    expect(find.byKey(AgentsHostUpdateBanner.buttonKey), findsNothing);

    // The host answers: it waits for an idle moment.
    updates.ingest(<String, dynamic>{
      'type': 'host_update_status',
      'version': '1.0.0',
      'latest': '1.2.0',
      'update_available': true,
      'policy': 'ask',
      'state': 'waiting_idle',
    });
    await tester.pump();
    expect(
      find.text('Installs as soon as no task is running.'),
      findsOneWidget,
    );
  });

  testWidgets('an update in progress shows no button', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_app(updates));
    updates.ingest(
      _route(
        version: '1.0.0',
        latest: '1.2.0',
        available: true,
        state: 'installing',
      ),
    );
    await tester.pump();
    expect(find.byKey(AgentsHostUpdateBanner.bannerKey), findsOneWidget);
    expect(find.byKey(AgentsHostUpdateBanner.buttonKey), findsNothing);
  });

  testWidgets('a failed send gives the button back', (
    WidgetTester tester,
  ) async {
    final AgentsHostUpdates offline = AgentsHostUpdates(
      send: (Map<String, dynamic> _) async => throw StateError('offline'),
    );
    await tester.pumpWidget(_app(offline));
    offline.ingest(_route(version: '1.0.0', latest: '1.1.0', available: true));
    await tester.pump();
    await tester.tap(find.byKey(AgentsHostUpdateBanner.buttonKey));
    await tester.pump();
    expect(find.byKey(AgentsHostUpdateBanner.buttonKey), findsOneWidget);
  });

  test('version compare and the app minimum', () {
    expect(compareHostVersions('1.10.0', '1.9.9'), greaterThan(0));
    expect(compareHostVersions('1.0.0', '1.0.0'), 0);
    expect(compareHostVersions('garbage', '0.0.1'), lessThan(0));
    final AgentsHostRelease? r = AgentsHostRelease.fromJson(<String, dynamic>{
      'version': '0.0.0',
      'state': 'disabled',
      'update_available': true,
    });
    expect(r!.needsUpdate, isFalse); // a developer checkout never nags
  });
}
