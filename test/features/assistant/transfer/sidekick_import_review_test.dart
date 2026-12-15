// The Sidekick import flow (CHAT-267): the review step and the page.
//
// PNGs of every screen: run with CHAT267_SHOTS=1 and they are written to
// _scratch/chat267/ (real fonts, the app's theme). A plain run writes
// nothing.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/assistant/transfer/sidekick_transfer_page.dart';
import 'package:chuk_chat/features/settings/services/app_theme_service.dart';
import 'package:chuk_chat/features/assistant/transfer/sidekick_import_controller.dart';
import 'package:chuk_chat/features/assistant/transfer/sidekick_memory_transfer.dart';
import 'package:chuk_chat/features/assistant/transfer/transfer_models.dart';
import 'package:chuk_chat/features/assistant/transfer/sidekick_import_review.dart';

import '../../../platform_specific/mobile/mobile_support.dart'
    show loadRealFonts;
import '../../../support/test_app.dart';

final bool _shots = Platform.environment['CHAT267_SHOTS'] == '1';

/// A host that saves everything and says how much.
SidekickMemoryTransfer _fakeHost(List<Map<String, dynamic>> sent) {
  late SidekickMemoryTransfer t;
  t = SidekickMemoryTransfer(
    capabilities: ValueNotifier<Set<String>>(<String>{'memory_transfer'}),
    send: (Map<String, dynamic> frame) async {
      sent.add(frame);
      scheduleMicrotask(
        () => t.handleFrame(<String, dynamic>{
          'type': 'memory_transfer',
          'transfer_id': frame['transfer_id'],
          'ok': true,
          'notes_added': (frame['notes'] as List?)?.length ?? 0,
          'archive_files': (frame['archive'] as List?)?.length ?? 0,
          'sections': <String>[
            if (frame['profile'] != null) 'profile',
            if (frame['instructions'] != null) 'standing_orders',
          ],
        }),
      );
    },
  );
  return t;
}

ParsedExport _chatGptExport({bool withInstructions = true}) => ParsedExport(
  source: AssistantSource.chatgpt,
  conversationCount: 412,
  messageCount: 5120,
  profile: withInstructions ? 'I live in Kiel and work as a developer.' : null,
  instructions: withInstructions ? 'Answer briefly, in German.' : null,
  userLines: <UserLine>[
    for (int i = 0; i < 40; i++)
      UserLine('I am planning my trip number $i to Lisbon with my kids', null),
  ],
  archive: <ArchivedChat>[
    for (int i = 0; i < 3; i++)
      ArchivedChat(id: 'c$i', title: 'Chat $i', markdown: '# Chat $i'),
  ],
);

SidekickImportController _controller(
  List<Map<String, dynamic>> sent, {
  ParsedExport? parsed,
}) => SidekickImportController(
  agentId: 'agent-1',
  agentName: 'Mila',
  transfer: _fakeHost(sent),
  parseFile: (
    String path, {
    AssistantSource? expected,
    bool includeArchive = false,
  }) async => parsed ?? _chatGptExport(),
  resolveModel: () async =>
      const DistillModel('deepseek/deepseek-v4.1-flash-1017', 'deepseek'),
  modelCall: (DistillModel m) =>
      (String system, String user) async =>
          'PROFILE | | The user has two kids.\n'
          'PREFERENCE | 2025-05-02 | The user likes hiking in Portugal.\n'
          'PROJECT | | The user plans a family trip to Lisbon.\n'
          'INSTRUCTION | | Use metric units.',
);

Future<void> _pump(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(412 * 2, 1100 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final ThemeData theme = AppThemeService.instance.buildTheme();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    ),
  );
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> _shot(WidgetTester tester, String name) async {
  await tester.pump(const Duration(milliseconds: 600));
  if (!_shots) return;
  await tester.runAsync(() async {
    final ui.Image image = await captureImage(
      tester.element(find.byType(MaterialApp)),
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final File out = File('_scratch/chat267/$name.png');
    out.parent.createSync(recursive: true);
    out.writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(() async {
    if (!_shots) return;
    await loadRealFonts();
    // The prompt box is drawn in the bundled mono font.
    final FontLoader mono = FontLoader('JetBrains Mono')
      ..addFont(
        File('assets/fonts/JetBrainsMono-wght.ttf')
            .readAsBytes()
            .then((List<int> b) => ByteData.sublistView(Uint8List.fromList(b))),
      );
    await mono.load();
  });
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('review: remove a note, the limit blocks save, save sends', (
    WidgetTester tester,
  ) async {
    final List<Map<String, dynamic>> sent = <Map<String, dynamic>>[];
    final SidekickImportController c = _controller(sent);
    c.readAnswer(
      '```\nPROFILE | | The user lives in Kiel.\n'
      'FACT | | The user has a dog.\nFACT | | The user likes jazz.\n```',
    );
    expect(c.stage, ImportStage.review);
    await _pump(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SidekickImportReview(controller: c),
        ),
      ),
    );
    expect(find.text('The user has a dog.'), findsOneWidget);
    expect(find.text('The user likes jazz.'), findsOneWidget);
    expect(find.textContaining('The user lives in Kiel.'), findsOneWidget);

    // Remove one note.
    await tester.tap(
      find.descendant(
        of: find.byKey(
          const ValueKey<String>('import-note-the user has a dog'),
        ),
        matching: find.byTooltip('Remove'),
      ),
    );
    await tester.pump();
    expect(find.text('The user has a dog.'), findsNothing);
    expect(c.notes, hasLength(1));

    // Too long instructions: the counter says so, save is blocked.
    await tester.enterText(
      find.byKey(const ValueKey<String>('import-instructions')),
      'x' * 900,
    );
    await tester.pump();
    expect(find.text('900 / 800'), findsOneWidget);
    expect(c.canSave, isFalse);
    await tester.tap(find.byKey(const ValueKey<String>('import-save')));
    await tester.pump();
    expect(sent, isEmpty);

    // Fixed: save sends only what is left.
    await tester.enterText(
      find.byKey(const ValueKey<String>('import-instructions')),
      'Answer in German.',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('import-save')));
    await tester.pump();
    await tester.pump();
    expect(sent, hasLength(1));
    expect(sent.single['notes'], <String>['The user likes jazz.']);
    expect(sent.single['instructions'], 'Answer in German.');
    expect(sent.single['profile'], 'The user lives in Kiel.');
    expect(c.stage, ImportStage.done);
  });

  testWidgets('file flow: pick, offer the distil step, review, save', (
    WidgetTester tester,
  ) async {
    final List<Map<String, dynamic>> sent = <Map<String, dynamic>>[];
    final SidekickImportController c = _controller(
      sent,
      parsed: _chatGptExport(withInstructions: false),
    );
    await _pump(
      tester,
      SidekickTransferPage(
        agentId: 'agent-1',
        agentName: 'Mila',
        controller: c,
        pickFile: () async => 'export.zip',
      ),
    );
    await _shot(tester, '1_home');
    await tester.tap(find.byKey(const ValueKey<String>('transfer-file')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey<String>('transfer-archive')));
    await tester.pump();
    expect(c.includeArchive, isTrue);
    await _shot(tester, '2_file_choose');

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('transfer-pick')),
    );
    await tester.tap(find.byKey(const ValueKey<String>('transfer-pick')));
    await tester.pump();
    await tester.pump();
    expect(c.stage, ImportStage.found);
    expect(
      find.byKey(const ValueKey<String>('transfer-distill-cost')),
      findsOneWidget,
    );
    expect(find.textContaining('This costs tokens'), findsOneWidget);
    await _shot(tester, '3_found_distill_offer');

    await tester.tap(find.byKey(const ValueKey<String>('transfer-distill')));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(c.stage, ImportStage.review);
    expect(find.text('The user likes hiking in Portugal.'), findsOneWidget);
    expect(c.instructions, 'Use metric units.');
    expect(c.profile, 'The user has two kids.');
    await _shot(tester, '4_review');

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('import-save')),
    );
    await tester.tap(find.byKey(const ValueKey<String>('import-save')));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(c.stage, ImportStage.done);
    expect(sent.single['archive'], hasLength(3));
    expect(sent.single['source'], 'chatgpt');
    await _shot(tester, '5_done');
  });

  testWidgets('prompt flow and export screen render', (
    WidgetTester tester,
  ) async {
    final List<Map<String, dynamic>> sent = <Map<String, dynamic>>[];
    await _pump(
      tester,
      SidekickTransferPage(
        agentId: 'agent-1',
        agentName: 'Mila',
        controller: _controller(sent),
        initialMode: SidekickTransferMode.prompt,
      ),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('transfer-source-claude')),
    );
    await tester.pump();
    expect(
      find.textContaining('your memory of me, my profile'),
      findsOneWidget,
    );
    await _shot(tester, '6_prompt');

    await _pump(
      tester,
      SidekickTransferPage(
        key: const ValueKey<String>('export'),
        agentId: 'agent-1',
        agentName: 'Mila',
        controller: _controller(sent),
        transfer: _fakeHost(sent),
        initialMode: SidekickTransferMode.export,
        saveFile: (bytes, name) async => name,
      ),
    );
    await _shot(tester, '7_export');
  });

  testWidgets('no overflow at 360 px and 1.3 text scale', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final SidekickImportController c = _controller(<Map<String, dynamic>>[]);
    c.readAnswer('```\nFACT | | ${'A long fact about the user. ' * 6}\n```');
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeService.instance.buildTheme(),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (BuildContext context, Widget? child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: SidekickTransferPage(
          agentId: 'agent-1',
          agentName: 'Mila',
          controller: c,
          initialMode: SidekickTransferMode.prompt,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.takeException(), isNull);
  });
}
