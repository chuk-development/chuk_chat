// CHAT-280: the Agents Files panel groups the container by what each file
// is (Skills, Memory, Transcripts, Files), names skills after their
// frontmatter, and a tap opens exactly the file the row names, in the file
// viewer, once.
//
// Set CHAT280_PNG=1 to also write PNGs (real fonts, dark theme) into
// _scratch/chat280/.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/features/chat/storage/agents_chat_store.dart';
import 'package:chuk_chat/shared/theme/theme_presets.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/features/chat/documents/chat_documents_panel.dart';
import 'package:chuk_chat/features/media/widgets/document_viewer.dart';
import 'package:chuk_chat/features/artifacts/widgets/sandbox_artifact_block.dart';

import '../platform_specific/mobile/mobile_support.dart';
import '../support/test_app.dart';

final bool _writePngs = Platform.environment['CHAT280_PNG'] == '1';

class _Relay implements AgentsRelayController, AgentsDocumentsControl {
  @override
  final ValueNotifier<AgentsRelayState> state = ValueNotifier(
    const AgentsRelayState(phase: AgentsRelayPhase.paired),
  );
  final events = StreamController<AgentsRelayInbound>.broadcast(sync: true);
  @override
  Stream<AgentsRelayInbound> get inbound => events.stream;
  final requests = <String?>[];
  @override
  Future<void> requestDocuments(String sessionKey, {String? id}) async =>
      requests.add(id);
  @override
  Future<void> requestAgentList() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  void send(Map<String, dynamic> payload) => events.add(
    AgentsRelayDocuments({'session_key': 'files-test', ...payload}),
  );
}

final double _stamp = DateTime(2026, 1, 5, 14, 3).millisecondsSinceEpoch / 1000;

Map<String, dynamic> _file(String path, {int size = 2048}) => {
  'id': 'file:$path',
  'title': path.split('/').last,
  'kind': 'file',
  'path': path,
  'size': size,
  'updated_at': _stamp,
};

/// The host's `document_read` answer for [path] with [text].
Map<String, dynamic> _read(String path, String text) => {
  'id': 'file:$path',
  'title': path.split('/').last,
  'kind': 'file',
  'mime': 'text/markdown',
  'data': base64Encode(utf8.encode(text)),
  'size': utf8.encode(text).length,
};

String _skill(String name, String description) =>
    '---\nname: $name\ndescription: $description\n---\n\n# $name\n\nBody.\n';

const String _transcript = 'transcript/host-abc-xyz.md';

final List<Map<String, dynamic>> _catalog = <Map<String, dynamic>>[
  _file(_transcript, size: 61850),
  _file('transcript/local-OSS-Models-7-80452299aa11.md', size: 136600),
  _file('skills/typst/SKILL.md', size: 2600),
  _file('skills/typst/templates/letter.md', size: 900),
  _file('skills/song-identify/SKILL.md', size: 13300),
  _file('skills/web-images/SKILL.md', size: 7100),
  _file('memory/agents.md', size: 415),
  _file('memory/soul.md', size: 709),
  _file('reports/q3.csv', size: 5000),
  _file('notes/todo.md', size: 300),
];

ThemeData _dark() => buildAppTheme(
  accent: kDefaultAccentColor,
  iconFg: kDefaultIconFgColor,
  bg: kDefaultBgColor,
  brightness: Brightness.dark,
  palette: kPlaneDarkPalette,
);

final GlobalKey _boundary = GlobalKey();

Future<void> _png(WidgetTester tester, String name) async {
  if (!_writePngs) return;
  final RenderRepaintBoundary rb = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundary),
  );
  await tester.runAsync(() async {
    final ui.Image image = await rb.toImage(pixelRatio: 1);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final File out = File('_scratch/chat280/$name.png');
    out.parent.createSync(recursive: true);
    out.writeAsBytesSync(data!.buffer.asUint8List());
  });
}

Future<_Relay> _mount(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final relay = _Relay();
  addTearDown(() async {
    await relay.events.close();
    relay.state.dispose();
  });
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: _dark(),
        darkTheme: _dark(),
        themeMode: ThemeMode.dark,
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ChatDocumentsPanel(
          sessionKey: 'files-test',
          controller: relay,
          agentName: 'Cloud computer',
          fullPage: true,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return relay;
}

/// Answers every skill read the panel asked for.
void _answerSkills(_Relay relay) {
  relay.send({
    'selected': _read(
      'skills/typst/SKILL.md',
      _skill('typst', 'Make a PDF from Typst markup, nicely typeset.'),
    ),
  });
  relay.send({
    'selected': _read(
      'skills/song-identify/SKILL.md',
      _skill('song-identify', 'Find the song in a video or a reel.'),
    ),
  });
  relay.send({
    'selected': _read(
      'skills/web-images/SKILL.md',
      _skill('web-images', 'Search the web for pictures and save them.'),
    ),
  });
}

Finder _hugeIcon(HugeIconData icon) =>
    find.byWidgetPredicate((Widget w) => w is HugeIcon && w.icon == icon);

void main() {
  setUpAll(() async {
    await loadRealFonts();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
    await ChatStorageService.reset();
    await AgentsChatStore.reset();
  });

  for (final (String label, Size size) in <(String, Size)>[
    ('desktop', const Size(360, 900)),
    ('phone', const Size(412, 915)),
  ]) {
    testWidgets('groups the container by kind and names skills ($label)', (
      tester,
    ) async {
      final relay = await _mount(tester, size);
      relay.send({'documents': _catalog});
      await tester.pump();

      // Every skill's SKILL.md is read once, for its name.
      expect(
        relay.requests.where((r) => r != null && r.endsWith('SKILL.md')),
        hasLength(3),
      );
      relay.events.add(
        const AgentsRelayAgentList(
          agents: <AgentsHostAgentName>[
            AgentsHostAgentName(agentId: 'host:abc@xyz', name: 'Nova'),
          ],
        ),
      );
      _answerSkills(relay);
      await tester.pumpAndSettle();
      await _png(tester, '${label}_list');

      expect(find.text('Cloud computer’s container'), findsOneWidget);
      expect(find.byKey(const ValueKey('files_group_skills')), findsOneWidget);
      expect(find.text('Skills'), findsOneWidget);
      expect(find.text('Memory'), findsOneWidget);
      // Named after the frontmatter, described by it; never "SKILL.md".
      expect(find.text('Typst'), findsOneWidget);
      expect(find.text('Song identify'), findsOneWidget);
      expect(find.text('Find the song in a video or a reel.'), findsOneWidget);
      expect(find.text('SKILL.md'), findsNothing);
      expect(_hugeIcon(HugeIcons.puzzle), findsNWidgets(3));
      expect(_hugeIcon(HugeIcons.aiBrain01), findsNWidgets(2));
      expect(find.text('agents.md'), findsOneWidget);
      expect(find.text('soul.md'), findsOneWidget);
      // A skill's other files sit under it, folded until asked for.
      expect(find.text('letter.md'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('files_skill_toggle_skills/typst')),
      );
      await tester.pumpAndSettle();
      expect(find.text('letter.md'), findsOneWidget);
      await _png(tester, '${label}_skill_open');

      // A group folds away and comes back.
      await tester.tap(find.byKey(const ValueKey('files_group_memory')));
      await tester.pumpAndSettle();
      expect(find.text('soul.md'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('files_group_memory')));
      await tester.pumpAndSettle();
      expect(find.text('soul.md'), findsOneWidget);

      // Transcripts: the roster's name, not the raw session key.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('files_group_files')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Transcripts'), findsOneWidget);
      expect(find.text('Nova'), findsOneWidget);
      expect(find.text('OSS Models 7'), findsOneWidget);
      expect(find.text('host-abc-xyz.md'), findsNothing);
      expect(_hugeIcon(HugeIcons.chatting01), findsNWidgets(2));
      await _png(tester, '${label}_list_bottom');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a tap opens exactly the tapped file, once, in the viewer', (
    tester,
  ) async {
    final relay = await _mount(tester, const Size(412, 915));
    relay.send({'documents': _catalog});
    _answerSkills(relay);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Typst'));
    await tester.pump();
    expect(relay.requests.last, 'file:skills/typst/SKILL.md');
    // An answer for another file (a skill read, say) arriving first opens
    // nothing.
    relay.send({'selected': _read('memory/soul.md', '# Soul\n\nI am Nova.')});
    // The reader still shows its loader, which never settles.
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(DocumentViewer), findsNothing);

    relay.send({
      'selected': _read(
        'skills/typst/SKILL.md',
        _skill('typst', 'Make a PDF from Typst markup, nicely typeset.'),
      ),
    });
    await tester.pumpAndSettle();
    expect(find.byType(DocumentViewer), findsOneWidget);
    expect(
      tester.widget<DocumentViewer>(find.byType(DocumentViewer)).fileName,
      'skills/typst/SKILL.md',
    );
    // The file itself, not a card that has to be opened again.
    expect(find.byType(SandboxArtifactBlock), findsNothing);
    await _png(tester, 'phone_viewer');

    // A second copy of the same answer does not stack a second viewer.
    relay.send({
      'selected': _read(
        'skills/typst/SKILL.md',
        _skill('typst', 'Make a PDF from Typst markup, nicely typeset.'),
      ),
    });
    await tester.pumpAndSettle();
    expect(find.byType(DocumentViewer), findsOneWidget);

    // Closing the viewer returns to the list, where it was.
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(DocumentViewer), findsNothing);
    expect(find.text('Typst'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a file that changed on disk is read again, not from memory', (
    tester,
  ) async {
    final relay = await _mount(tester, const Size(412, 915));
    relay.send({'documents': _catalog});
    relay.send({'selected': _read('memory/soul.md', '# Old soul')});
    await tester.pumpAndSettle();
    // The list now says the file is newer than the copy the panel holds.
    relay.send({
      'documents': <Map<String, dynamic>>[
        {..._file('memory/soul.md', size: 900), 'updated_at': _stamp + 60},
      ],
    });
    relay.state.value = const AgentsRelayState(phase: AgentsRelayPhase.closed);
    await tester.pump();
    await tester.tap(find.text('soul.md'));
    await tester.pumpAndSettle();
    // Offline with no current copy: no stale text, an honest message.
    expect(find.byType(DocumentViewer), findsNothing);
    expect(find.text('This document is not on the device yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search matches skill names, descriptions and transcripts', (
    tester,
  ) async {
    final relay = await _mount(tester, const Size(412, 915));
    relay.send({'documents': _catalog});
    _answerSkills(relay);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'typeset');
    await tester.pumpAndSettle();
    expect(find.text('Typst'), findsOneWidget);
    expect(find.text('Song identify'), findsNothing);
    expect(find.text('soul.md'), findsNothing);

    await tester.enterText(find.byType(TextField), 'song');
    await tester.pumpAndSettle();
    expect(find.text('Song identify'), findsOneWidget);
    expect(find.text('Typst'), findsNothing);

    await tester.enterText(find.byType(TextField), 'oss models');
    await tester.pumpAndSettle();
    expect(find.text('OSS Models 7'), findsOneWidget);
    expect(find.text('Typst'), findsNothing);

    // A file inside a skill is found and shown under its skill.
    await tester.enterText(find.byType(TextField), 'letter');
    await tester.pumpAndSettle();
    expect(find.text('Typst'), findsOneWidget);
    expect(find.text('letter.md'), findsOneWidget);
    await _png(tester, 'phone_search');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Files tab browses folders and names skill folders', (
    tester,
  ) async {
    final relay = await _mount(tester, const Size(412, 915));
    relay.send({'documents': _catalog});
    _answerSkills(relay);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Files').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('skills'));
    await tester.pumpAndSettle();
    expect(find.text('Typst'), findsOneWidget);
    expect(find.textContaining('Find the song'), findsOneWidget);
    await _png(tester, 'phone_folder_skills');
    expect(tester.takeException(), isNull);
  });
}
