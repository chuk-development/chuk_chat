// The Memory screen of a Sidekick: every state, both layouts, every action.
//
// PNGs: run with MEMORY_SHOTS=1 and they are written to
// _scratch/topic_memory/ (real fonts, the app's theme). A plain run writes
// nothing.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/assistant/memory/sidekick_memory_controller.dart';
import 'package:chuk_chat/features/assistant/memory/sidekick_memory_page.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_service.dart';
import 'package:chuk_chat/features/settings/services/app_theme_service.dart';
import 'package:chuk_chat/features/settings/widgets/settings_surface.dart';

import '../../../platform_specific/mobile/mobile_support.dart'
    show loadRealFonts;
import '../../../support/test_app.dart';
import 'memory_fakes.dart';

final bool _shots = Platform.environment['MEMORY_SHOTS'] == '1';

const Size _phone = Size(412, 915);
const Size _desktop = Size(1440, 900);

Finder _key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  setUpAll(() async {
    if (_shots) await loadRealFonts();
  });
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  late FakeMemoryHost host;

  Future<void> pump(
    WidgetTester tester, {
    Size size = _phone,
    double textScale = 1,
    Locale? locale,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final SidekickMemoryController c = SidekickMemoryController(
      service: host.service(),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      // The wait for an answer that this host never gives.
      await tester.pump(const Duration(seconds: 61));
      c.dispose();
    });
    final Widget page = SidekickMemoryPage(
      agentId: 'agent-1',
      agentName: 'Mila',
      controller: c,
    );
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: locale,
        theme: AppThemeService.instance.buildTheme(),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (BuildContext context, Widget? child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child ?? const SizedBox(),
        ),
        home: size.width < 600
            ? page
            // The panel a desktop window opens it in.
            : Scaffold(
                body: SettingsModalFrame(
                  builder: (_, _) => SettingsSurfaceNavigator(
                    builder: (_) => page,
                    onClose: () {},
                  ),
                ),
              ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> tap(WidgetTester tester, String key) async {
    // In the middle: at the top edge the floating header covers it.
    await Scrollable.ensureVisible(tester.element(_key(key)), alignment: 0.5);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(_key(key));
    await settle(tester);
  }

  Future<void> shot(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull);
    if (!_shots) return;
    await tester.runAsync(() async {
      // The SVG icons load outside the fake clock.
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() async {
      final ui.Image image = await captureImage(
        tester.element(find.byType(MaterialApp)),
      );
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final File out = File('_scratch/topic_memory/$name.png');
      out.parent.createSync(recursive: true);
      out.writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  List<Map<String, dynamic>> edits() => host.ofType('memory_edit');

  setUp(() => host = FakeMemoryHost()..fill(DateTime.now()));

  group('states', () {
    testWidgets('offline, then the list by itself', (
      WidgetTester tester,
    ) async {
      host.state.value = MemoryHostState.offline;
      await pump(tester);
      expect(_key('memory-offline'), findsOneWidget);
      await shot(tester, 'phone_offline');
      host.state.value = MemoryHostState.ready;
      await settle(tester);
      expect(_key('memory-topic-tile-home/car.md'), findsOneWidget);
      // Gone again: the text stays, the buttons rest.
      host.state.value = MemoryHostState.offline;
      await settle(tester);
      expect(_key('memory-offline-note'), findsOneWidget);
      await tap(tester, 'memory-undo-c1');
      expect(edits(), isEmpty);
    });

    testWidgets('old host', (WidgetTester tester) async {
      host.state.value = MemoryHostState.unsupported;
      await pump(tester);
      expect(_key('memory-unsupported'), findsOneWidget);
      expect(host.sent, isEmpty);
      await shot(tester, 'phone_old_host');
    });

    testWidgets('loading, then an error with a way on', (
      WidgetTester tester,
    ) async {
      host.silent.add('memory_topics');
      await pump(tester);
      expect(_key('memory-loading'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      expect(_key('memory-error'), findsOneWidget);
      await shot(tester, 'phone_error');
      host.silent.clear();
      await tap(tester, 'memory-state-action');
      expect(_key('memory-list'), findsOneWidget);
    });

    testWidgets('empty says what to do', (WidgetTester tester) async {
      host
        ..topics = <Map<String, dynamic>>[]
        ..changes = <Map<String, dynamic>>[]
        ..conflicts = <Map<String, dynamic>>[];
      await pump(tester);
      expect(_key('memory-empty'), findsOneWidget);
      await shot(tester, 'phone_empty');
      expect(
        find.textContaining('drop files or a ZIP into the chat'),
        findsOneWidget,
      );
    });
  });

  group('phone', () {
    testWidgets('topics by folder, recent changes with undo', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      for (final String folder in <String>['Home', 'People', 'Work', 'Other']) {
        expect(find.text(folder), findsOneWidget, reason: folder);
      }
      expect(find.text('4 facts · changed 12 min ago'), findsOneWidget);
      await shot(tester, 'phone_list');
      expect(_key('memory-change-c3'), findsNothing);
      await tap(tester, 'memory-recent-all');
      expect(_key('memory-change-c4'), findsOneWidget);
      await tap(tester, 'memory-undo-c1');
      expect(edits().single, containsPair('op', 'undo'));
      expect(edits().single, containsPair('id', 'c1'));
      expect(_key('memory-change-c1'), findsNothing);
      await tester.ensureVisible(_key('memory-topic-tile-health.md'));
      await shot(tester, 'phone_list_end');
    });

    testWidgets('a conflict asks, and the answer goes out', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      expect(find.text('Which one is right?'), findsOneWidget);
      await tap(tester, 'memory-right-f11');
      expect(edits().single, containsPair('op', 'resolve'));
      expect(edits().single, containsPair('id', 'f11'));
      expect(find.text('Which one is right?'), findsNothing);
    });

    testWidgets('both right', (WidgetTester tester) async {
      await pump(tester);
      await tap(tester, 'memory-both-f10|f11');
      expect(edits().single, containsPair('op', 'keep_both'));
    });

    testWidgets('topic: source on tap, history closed, dates', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      await tap(tester, 'memory-topic-tile-home/car.md');
      expect(
        find.text('The user\'s car: model, service, insurance and tyres.'),
        findsOneWidget,
      );
      expect(find.text('The insurance is with HUK.'), findsNothing);
      expect(_key('memory-source-f2'), findsNothing);
      await tap(tester, 'memory-fact-f2');
      expect(_key('memory-source-f2'), findsOneWidget);
      expect(
        find.text('Voice note: 22 December, 9:14 · Dec 22, 2026'),
        findsOneWidget,
      );
      expect(find.textContaining('moved the car insurance'), findsOneWidget);
      await shot(tester, 'phone_topic');
      await tap(tester, 'memory-history');
      expect(find.text('The insurance is with HUK.'), findsOneWidget);
      expect(find.text('until Dec 22, 2026'), findsOneWidget);
      // An old fact is only read or deleted.
      await tap(tester, 'memory-fact-f5');
      expect(_key('memory-edit-f5'), findsNothing);
      expect(_key('memory-forget-f5'), findsOneWidget);
      await shot(tester, 'phone_topic_history');
      // Back on the list, nothing is open any more.
      await tester.pageBack();
      await settle(tester);
      expect(_key('memory-list'), findsOneWidget);
    });

    testWidgets('edit and move', (WidgetTester tester) async {
      await pump(tester);
      await tap(tester, 'memory-topic-tile-home/car.md');
      await tap(tester, 'memory-fact-f1');
      await tap(tester, 'memory-edit-f1');
      await shot(tester, 'phone_edit');
      await tester.enterText(_key('memory-edit-text'), 'The car is a Polo.');
      await tap(tester, 'memory-edit-save');
      expect(edits().last, containsPair('op', 'edit'));
      expect(edits().last, containsPair('text', 'The car is a Polo.'));
      await tap(tester, 'memory-move-fact-f1');
      expect(_key('memory-move-home/car.md'), findsNothing);
      await shot(tester, 'phone_move');
      await tap(tester, 'memory-move-health.md');
      expect(edits().last, containsPair('op', 'move'));
      expect(edits().last, containsPair('path', 'health.md'));
    });

    testWidgets('forget asks first', (WidgetTester tester) async {
      await pump(tester);
      await tap(tester, 'memory-topic-tile-home/car.md');
      await tap(tester, 'memory-fact-f1');
      await tap(tester, 'memory-forget-f1');
      expect(_key('memory-forget-confirm'), findsOneWidget);
      expect(edits(), isEmpty);
      await shot(tester, 'phone_forget');
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(edits(), isEmpty);
      await tap(tester, 'memory-forget-f1');
      await tap(tester, 'memory-forget-yes');
      expect(edits().single, containsPair('op', 'forget'));
      expect(_key('memory-fact-f1'), findsNothing);
    });

    testWidgets('a refused edit says why', (WidgetTester tester) async {
      host.refuse['memory_edit'] = 'The file is locked.';
      await pump(tester);
      await tap(tester, 'memory-undo-c2');
      expect(find.text('The file is locked.'), findsOneWidget);
      expect(_key('memory-change-c2'), findsOneWidget);
    });

    testWidgets('search over all facts, a hit opens its topic', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      await tester.enterText(find.byType(TextField), 'insurance');
      await settle(tester);
      expect(_key('memory-hit-f2'), findsOneWidget);
      expect(find.text('Car · until Dec 22, 2026'), findsOneWidget);
      expect(find.text('Recently learned'), findsNothing);
      await shot(tester, 'phone_search');
      await tester.enterText(find.byType(TextField), 'submarine');
      await settle(tester);
      expect(_key('memory-search-none'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'HUK');
      await settle(tester);
      // The hit is an old fact: the history opens for it.
      await tap(tester, 'memory-hit-f5');
      expect(_key('memory-source-f5'), findsOneWidget);
    });

    testWidgets('German: the list, a topic, forget', (
      WidgetTester tester,
    ) async {
      host.refuse['memory_edit'] = '';
      await pump(tester, locale: const Locale('de'));
      for (final String text in <String>[
        'Erinnerung',
        'Alles durchsuchen, was er weiß',
        'Bitte prüfen',
        'Was stimmt?',
        'Beides stimmt',
        'Zuletzt gelernt',
        '4 Fakten · geändert vor 12 Min.',
        'Sonstiges',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.textContaining('Sprachnotiz'), findsOneWidget);
      await shot(tester, 'phone_german_list');
      await tap(tester, 'memory-topic-tile-home/car.md');
      await tap(tester, 'memory-fact-f2');
      await tap(tester, 'memory-history');
      expect(find.text('Du hast gesagt'), findsOneWidget);
      expect(find.text('Nicht mehr aktuell'), findsOneWidget);
      expect(find.text('2 alte Fakten'), findsOneWidget);
      expect(find.text('bis 22. Dez. 2026'), findsOneWidget);
      await shot(tester, 'phone_german_topic');
      await tap(tester, 'memory-forget-f2');
      expect(find.text('Für immer vergessen?'), findsOneWidget);
      await tap(tester, 'memory-forget-yes');
      // A refusal without a reason has words of its own.
      expect(
        find.text('Das hat nicht geklappt. Versuch es noch einmal.'),
        findsOneWidget,
      );
    });

    testWidgets('German: the states', (WidgetTester tester) async {
      host.state.value = MemoryHostState.offline;
      await pump(tester, locale: const Locale('de'));
      expect(find.text('Dein Computer ist offline'), findsOneWidget);
      expect(find.textContaining('Die Erinnerung von Mila'), findsOneWidget);
      host.state.value = MemoryHostState.unsupported;
      await settle(tester);
      expect(find.text('Dein Computer braucht ein Update'), findsOneWidget);
    });

    testWidgets('no overflow at 360 px and 1.3 text scale', (
      WidgetTester tester,
    ) async {
      await pump(tester, size: const Size(360, 780), textScale: 1.3);
      expect(tester.takeException(), isNull);
      await tap(tester, 'memory-topic-tile-home/car.md');
      await tap(tester, 'memory-fact-f2');
      await tap(tester, 'memory-history');
      await shot(tester, 'phone_small_large_text');
    });

    testWidgets('the mark of a fact is centred on its first line', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      await tap(tester, 'memory-topic-tile-home/car.md');
      final Finder fact = _key('memory-fact-f2');
      final Rect dot = tester.getRect(
        find.descendant(
          of: fact,
          matching: find.byWidgetPredicate(
            (Widget w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).shape == BoxShape.circle,
          ),
        ),
      );
      final Finder text = find.descendant(
        of: fact,
        matching: find.textContaining('The insurance is with Allianz'),
      );
      final double line =
          (tester.widget<Text>(text).style?.fontSize ?? 0) * 1.5;
      expect(dot.center.dy, closeTo(tester.getRect(text).top + line / 2, 1));
    });
  });

  group('desktop', () {
    testWidgets('topics left, what is new right, then the topic', (
      WidgetTester tester,
    ) async {
      await pump(tester, size: _desktop);
      expect(_key('memory-news'), findsOneWidget);
      // There is room: every change shows.
      expect(_key('memory-change-c4'), findsOneWidget);
      await shot(tester, 'desktop_news');
      await tap(tester, 'memory-topic-tile-home/car.md');
      await tap(tester, 'memory-fact-f2');
      expect(_key('memory-topic-home/car.md'), findsOneWidget);
      expect(_key('memory-topic-tile-people/anna.md'), findsOneWidget);
      final Rect rail = tester.getRect(_key('memory-topic-tile-home/car.md'));
      final Rect text = tester.getRect(_key('memory-fact-f2'));
      expect(text.left, greaterThan(rail.right));
      await shot(tester, 'desktop_topic');
      await tap(tester, 'memory-news-tile');
      expect(_key('memory-news'), findsOneWidget);
    });

    testWidgets('search on the left opens the hit on the right', (
      WidgetTester tester,
    ) async {
      await pump(tester, size: _desktop);
      await tester.enterText(find.byType(TextField), 'huk');
      await settle(tester);
      await tap(tester, 'memory-hit-f5');
      expect(_key('memory-source-f5'), findsOneWidget);
      expect(_key('memory-hit-f5'), findsOneWidget);
      await shot(tester, 'desktop_search');
    });

    testWidgets('states', (WidgetTester tester) async {
      host.state.value = MemoryHostState.offline;
      await pump(tester, size: _desktop);
      expect(_key('memory-offline'), findsOneWidget);
      await shot(tester, 'desktop_offline');
    });
  });

  group('files being read', () {
    testWidgets('the progress shows over the list and goes away', (
      WidgetTester tester,
    ) async {
      host.reading = <String, Object>{'total': 40, 'done': 12, 'failed': 2};
      await pump(tester);
      expect(find.text('Reading your files'), findsOneWidget);
      expect(find.text('12 of 40 · 2 could not be read'), findsOneWidget);
      await shot(tester, 'phone_reading');
      host.reading = <String, Object>{'total': 40, 'done': 38, 'failed': 2};
      // It is asked for again without a push.
      await tester.pump(const Duration(seconds: 9));
      await settle(tester);
      expect(_key('memory-reading'), findsNothing);
    });

    testWidgets('it shows in place of the empty state too', (
      WidgetTester tester,
    ) async {
      host
        ..topics = <Map<String, dynamic>>[]
        ..changes = <Map<String, dynamic>>[]
        ..conflicts = <Map<String, dynamic>>[]
        ..reading = <String, Object>{'total': 40, 'done': 0, 'failed': 0};
      await pump(tester);
      expect(_key('memory-reading'), findsOneWidget);
      expect(_key('memory-empty'), findsNothing);
    });
  });
}
