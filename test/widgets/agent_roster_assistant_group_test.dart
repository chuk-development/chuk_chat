// CHAT-277: the user's PC and the cloud computer both sit in "Your
// assistant", on the desktop pane and on the phone. The PC comes first, the
// cloud computer second; each row says which computer it is; a computer that
// is down stays in the group, greyed, with "Offline". Sidekicks stay under
// "Sidekicks".
//
// Set ROSTER_ASSISTANT_PNG=1 to also write PNGs (desktop pane and phone,
// real fonts, dark theme) into _scratch/chat277/.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/agents/models/agents_agent.dart';
import 'package:chuk_chat/features/agents/roster/agent_roster_source.dart';
import 'package:chuk_chat/features/agents/pairing/agents_pairing_store.dart';
import 'package:chuk_chat/features/agents/roster/roster_pins.dart';
import 'package:chuk_chat/shared/theme/theme_presets.dart';
import 'package:chuk_chat/features/agents/widgets/agent_roster_view.dart';
import 'package:chuk_chat/features/agents/hosts/agents_host_tag.dart';

import '../platform_specific/mobile/mobile_support.dart';
import '../support/test_app.dart';

final bool _writePngs = Platform.environment['ROSTER_ASSISTANT_PNG'] == '1';

const String _pcHost = 'pc-dev';
const String _cloudHost = 'cloud-dev';
const String _pcAgent = 'host:cowork-host';
const String _cloudAgent = 'host:cowork-host@$_cloudHost';

final GlobalKey _boundary = GlobalKey();

AgentsStoredPairing _pairing(String hostId, AgentsHostKind kind) =>
    AgentsStoredPairing(
      hostUrl: Uri.parse('wss://api.chuk.chat/v2/relay/ws?cw_device=$hostId'),
      channelId: 'chan-$hostId',
      channelKey: Uint8List(32),
      peerDeviceId: 'cowork-host',
      peerPublicKey: SimplePublicKey(
        List<int>.filled(32, 1),
        type: KeyPairType.ed25519,
      ),
      kind: kind,
    );

AgentsAgent _host(String id, String name, String hostId) => AgentsAgent(
  id: id,
  name: name,
  onHost: true,
  hostId: hostId,
  threads: <AgentsThreadInfo>[AgentsThreadInfo(key: id, title: 'General')],
);

AgentsAgent _sidekick(String id, String name, String hostId, int hour) =>
    AgentsAgent(
      id: id,
      name: name,
      hostId: hostId,
      lastActivity: DateTime(2026, 12, 11, hour),
      threads: <AgentsThreadInfo>[AgentsThreadInfo(key: id, title: 'General')],
    );

/// The roster as the store keeps it: the cloud computer's agent came
/// later and was put first ([LocalAgentRosterSource.ensureHostAgent]), so
/// the order of the group cannot come from the roster order.
LocalAgentRosterSource _roster() => LocalAgentRosterSource(
  seed: <AgentsAgent>[
    _host(_cloudAgent, 'Cloud computer', _cloudHost),
    _host(_pcAgent, 'Your computer', _pcHost),
    _sidekick('local:lora', 'Fireworks Lora', _pcHost, 18),
    _sidekick('local:wahl', 'Wahlradar', _cloudHost, 9),
    _sidekick('local:mail', 'Mail-Assistent', _pcHost, 7),
  ],
);

void _publish({bool cloudOnline = true}) {
  AgentsHostLabels.instance.update(
    <AgentsStoredPairing>[
      _pairing(_pcHost, AgentsHostKind.pc),
      _pairing(_cloudHost, AgentsHostKind.cloud),
    ],
    _pcHost,
    online: <String, bool>{_pcHost: true, _cloudHost: cloudOnline},
  );
}

ThemeData _dark() => buildAppTheme(
  accent: kDefaultAccentColor,
  iconFg: kDefaultIconFgColor,
  bg: kDefaultBgColor,
  brightness: Brightness.dark,
  palette: kPlaneDarkPalette,
);

Future<void> _pump(
  WidgetTester tester,
  LocalAgentRosterSource source, {
  bool phone = false,
  Size size = const Size(320, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: MaterialApp(
        theme: _dark(),
        darkTheme: _dark(),
        themeMode: ThemeMode.dark,
        debugShowCheckedModeBanner: false,
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: AgentRosterView(
            phone: phone,
            source: source,
            onSelect: (_, _) {},
            onAddAgent: () {},
            onToggleCollapsed: phone ? () {} : null,
            onOpenSettings: () {},
            accountLabel: 'Chuk Finley',
            mainAgentSection: true,
            now: () => DateTime(2026, 12, 11, 20),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _png(WidgetTester tester, String name) async {
  if (!_writePngs) return;
  final RenderRepaintBoundary rb = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundary),
  );
  await tester.runAsync(() async {
    final ui.Image image = await rb.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final File out = File('_scratch/chat277/$name.png');
    out.parent.createSync(recursive: true);
    out.writeAsBytesSync(data!.buffer.asUint8List());
  });
}

double _top(WidgetTester tester, Finder f) => tester.getRect(f).top;

Finder _tile(String id) => find.byKey(ValueKey<String>('agent-tile-$id'));

void main() {
  setUpAll(() async {
    if (_writePngs) await loadRealFonts();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    RosterPins.instance.reset();
    AgentsHostLabels.instance.reset();
  });

  tearDown(() {
    RosterPins.instance.reset();
    AgentsHostLabels.instance.reset();
  });

  group('rosterAssistantGroup', () {
    test('one computer: the main agent alone, as before', () {
      final List<AgentsAgent> agents = <AgentsAgent>[
        _host(_pcAgent, 'Your computer', _pcHost),
        _sidekick('local:a', 'A', _pcHost, 1),
      ];
      expect(rosterAssistantGroup(agents, 'local:a').map((a) => a.id), <String>[
        'local:a',
      ]);
    });

    test('two computers: both, PC first, a chosen main agent on top', () {
      final List<AgentsAgent> agents = _roster().visibleAgents;
      int rank(AgentsAgent a) => a.hostId == _pcHost ? 0 : 1;
      expect(
        rosterAssistantGroup(agents, null, hostRank: rank).map((a) => a.id),
        <String>[_pcAgent, _cloudAgent],
      );
      expect(
        rosterAssistantGroup(
          agents,
          'local:lora',
          hostRank: rank,
        ).map((a) => a.id),
        <String>['local:lora', _pcAgent, _cloudAgent],
      );
      expect(
        rosterAssistantGroup(
          agents,
          _cloudAgent,
          hostRank: rank,
        ).map((a) => a.id),
        <String>[_cloudAgent, _pcAgent],
      );
      // The rest follows the group, once each.
      expect(
        rosterMainOrder(
          agents,
          const <String>{},
          null,
          hostRank: rank,
        ).map((a) => a.id),
        <String>[
          _pcAgent,
          _cloudAgent,
          'local:lora',
          'local:wahl',
          'local:mail',
        ],
      );
    });
  });

  for (final bool phone in <bool>[false, true]) {
    final String shape = phone ? 'phone' : 'desktop';

    testWidgets('$shape: both computers in "Your assistant", PC first, '
        'named apart', (tester) async {
      _publish();
      final LocalAgentRosterSource source = _roster();
      addTearDown(source.dispose);
      await _pump(
        tester,
        source,
        phone: phone,
        size: phone ? const Size(412, 915) : const Size(320, 800),
      );

      expect(find.text('Your assistant'), findsOneWidget);
      final double assistant = _top(tester, find.text('Your assistant'));
      final double sidekicks = _top(tester, find.text('Sidekicks'));
      final double pc = _top(tester, _tile(_pcAgent));
      final double cloud = _top(tester, _tile(_cloudAgent));
      expect(assistant, lessThan(pc));
      expect(pc, lessThan(cloud));
      expect(cloud, lessThan(sidekicks));
      for (final String id in <String>[
        'local:lora',
        'local:wahl',
        'local:mail',
      ]) {
        expect(_top(tester, _tile(id)), greaterThan(sidekicks));
      }
      // Names and computer tags tell them apart.
      expect(
        find.descendant(
          of: _tile(_pcAgent),
          matching: find.text('Your computer'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _tile(_cloudAgent),
          matching: find.text('Cloud computer'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _tile(_pcAgent), matching: find.text('PC')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _tile(_cloudAgent), matching: find.text('Cloud')),
        findsOneWidget,
      );
      expect(find.text('Offline'), findsNothing);
      await _png(tester, '${shape}_online');
    });

    testWidgets('$shape: a computer that is down stays, greyed, with its '
        'state', (tester) async {
      _publish(cloudOnline: false);
      final LocalAgentRosterSource source = _roster();
      addTearDown(source.dispose);
      await _pump(
        tester,
        source,
        phone: phone,
        size: phone ? const Size(412, 915) : const Size(320, 800),
      );

      final double pc = _top(tester, _tile(_pcAgent));
      final double cloud = _top(tester, _tile(_cloudAgent));
      expect(pc, lessThan(cloud));
      expect(cloud, lessThan(_top(tester, find.text('Sidekicks'))));
      expect(
        find.byKey(ValueKey<String>('roster-host-offline-$_cloudAgent')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey<String>('roster-host-offline-$_pcAgent')),
        findsNothing,
      );
      final Opacity dim = tester.widget<Opacity>(
        find
            .ancestor(of: _tile(_cloudAgent), matching: find.byType(Opacity))
            .first,
      );
      expect(dim.opacity, lessThan(1));
      expect(
        find.ancestor(of: _tile(_pcAgent), matching: find.byType(Opacity)),
        findsNothing,
      );
      // A sidekick on the computer that is down keeps its normal row.
      expect(
        find.byKey(const ValueKey<String>('roster-host-offline-local:wahl')),
        findsNothing,
      );
      await _png(tester, '${shape}_cloud_offline');
    });
  }

  testWidgets('a chosen main agent leads, both computers follow it', (
    tester,
  ) async {
    _publish();
    RosterPins.instance.setMainAgent('local:lora');
    final LocalAgentRosterSource source = _roster();
    addTearDown(source.dispose);
    await _pump(tester, source);

    final double lora = _top(tester, _tile('local:lora'));
    final double pc = _top(tester, _tile(_pcAgent));
    final double cloud = _top(tester, _tile(_cloudAgent));
    final double sidekicks = _top(tester, find.text('Sidekicks'));
    expect(lora, lessThan(pc));
    expect(pc, lessThan(cloud));
    expect(cloud, lessThan(sidekicks));
    expect(_top(tester, _tile('local:wahl')), greaterThan(sidekicks));
  });
}
