// The history of the memory on screen: every state, both layouts, and each
// way back.
//
// PNGs: run with MEMORY_SHOTS=1 and they are written to
// _scratch/topic_memory/history/. A plain run writes nothing.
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
  // Always: the square test font is twice as wide as the text a user sees.
  setUpAll(loadRealFonts);

  late FakeMemoryHost host;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final DateTime now = DateTime.now();
    host = FakeMemoryHost()
      ..fill(now)
      ..fillHistory(now);
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> pump(
    WidgetTester tester, {
    Size size = _phone,
    double textScale = 1,
    Locale locale = const Locale('en'),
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
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    if (Scrollable.maybeOf(tester.element(_key(key).last)) != null) {
      await Scrollable.ensureVisible(
        tester.element(_key(key).last),
        alignment: 0.5,
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(_key(key).last);
    await settle(tester);
  }

  Future<void> shot(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull);
    if (!_shots) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 250)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() async {
      final ui.Image image = await captureImage(
        tester.element(find.byType(MaterialApp)),
      );
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final File out = File('_scratch/topic_memory/history/$name.png');
      out.parent.createSync(recursive: true);
      out.writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  List<Map<String, dynamic>> steps() => host.ofType('memory_restore');

  const List<Map<String, dynamic>> collision = <Map<String, dynamic>>[
    <String, dynamic>{
      'path': 'people/anna.md',
      'title': 'Anna',
      'fact_id': 'f20',
      'then': 'Anna lives in Lübeck.',
      'now': 'Anna lives in Hamburg.',
    },
  ];

  group('entry point', () {
    testWidgets('an old host shows no history', (WidgetTester tester) async {
      host.capabilities.value = const <String>{kTopicMemoryCapability};
      await pump(tester);
      expect(_key('memory-open-history'), findsNothing);
      expect(_key('memory-change-c1'), findsOneWidget);
      await tap(tester, 'memory-topic-tile-home/car.md');
      expect(_key('memory-open-history'), findsNothing);
    });

    testWidgets('an empty memory can still be filled from the history', (
      WidgetTester tester,
    ) async {
      host
        ..topics = <Map<String, dynamic>>[]
        ..changes = <Map<String, dynamic>>[]
        ..conflicts = <Map<String, dynamic>>[];
      await pump(tester);
      expect(_key('memory-empty'), findsOneWidget);
      await tap(tester, 'memory-open-history');
      expect(_key('memory-entry-v9'), findsOneWidget);
    });

    testWidgets('recently learned: text, take back, undo', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      expect(find.textContaining('with Allianz'), findsOneWidget);
      expect(find.text('Before: The user runs once a week.'), findsOneWidget);
      await shot(tester, 'phone_memory');
      await tap(tester, 'memory-recent-undo-v8');
      expect(steps().single, containsPair('version', 'v8'));
      expect(steps().single, containsPair('to', 'before'));
      expect(host.ofType('memory_edit'), isEmpty);
      expect(_key('memory-recent-v8'), findsNothing);
      expect(find.text('Taken back.'), findsOneWidget);
      await tester.tap(find.text('Undo').last);
      await settle(tester);
      expect(steps().last, containsPair('version', 'r6'));
      expect(_key('memory-recent-v8'), findsOneWidget);
    });
  });

  group('states', () {
    testWidgets('loading, error, retry', (WidgetTester tester) async {
      await pump(tester);
      host.silent.add('memory_versions');
      await tap(tester, 'memory-open-history');
      expect(_key('memory-history-loading'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      expect(_key('memory-history-error'), findsOneWidget);
      await shot(tester, 'phone_error');
      host.silent.clear();
      await tap(tester, 'memory-state-action');
      expect(_key('memory-entry-v9'), findsOneWidget);
    });

    testWidgets('empty', (WidgetTester tester) async {
      host.versions = <Map<String, dynamic>>[];
      await pump(tester);
      await tap(tester, 'memory-open-history');
      expect(_key('memory-history-empty'), findsOneWidget);
      await shot(tester, 'phone_empty');
    });

    testWidgets('offline: the list stays, the buttons rest, then it is back', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      host.state.value = MemoryHostState.offline;
      await settle(tester);
      await tap(tester, 'memory-open-history');
      expect(_key('memory-history-offline'), findsOneWidget);
      await shot(tester, 'phone_offline');
      host.state.value = MemoryHostState.ready;
      await settle(tester);
      expect(_key('memory-entry-v9'), findsOneWidget);
      await tap(tester, 'memory-entry-v9');
      host.state.value = MemoryHostState.offline;
      await settle(tester);
      expect(find.text('Anna lives in Kiel.'), findsOneWidget);
      await tap(tester, 'memory-back-v9');
      expect(steps(), isEmpty);
    });
  });

  group('phone', () {
    testWidgets('by day, newest first, in plain words', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      await tap(tester, 'memory-open-history');
      for (final String text in <String>[
        'Today',
        'Yesterday',
        '2 facts added, 1 changed, 1 no longer true',
        '38 facts added, 4 changed',
        'Website relaunch, Flat in Kiel and 3 more',
        'About you',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(
        find.textContaining('Sidekick · Voice note · 9:14'),
        findsOneWidget,
      );
      expect(
        find.textContaining('File import · notes-2026.zip'),
        findsOneWidget,
      );
      expect(find.textContaining('Clean-up'), findsOneWidget);
      // Nothing to go back over on the newest day.
      expect(_key('memory-day-back-v9'), findsNothing);
      expect(_key('memory-day-back-v7'), findsOneWidget);
      expect(
        tester.getTopLeft(_key('memory-entry-v9')).dy,
        lessThan(tester.getTopLeft(_key('memory-entry-v8')).dy),
      );
      await shot(tester, 'phone_list');
    });

    testWidgets('the icon is centred on the first line', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      await tap(tester, 'memory-open-history');
      final Finder tile = _key('memory-entry-v8');
      final Finder text = find.descendant(
        of: tile,
        matching: find.text('1 fact changed'),
      );
      final Rect icon = tester.getRect(
        find
            .descendant(
              of: tile,
              matching: find.byWidgetPredicate(
                (Widget w) => w is Center && w.child != null,
              ),
            )
            .first,
      );
      final Rect line = tester.getRect(text);
      expect(icon.center.dy, closeTo(line.center.dy, 1));
    });

    testWidgets('more pages come while scrolling', (WidgetTester tester) async {
      host.fillHistory(DateTime.now(), older: 60);
      await pump(tester);
      await tap(tester, 'memory-open-history');
      expect(host.ofType('memory_versions').last['before'], isNull);
      await tester.scrollUntilVisible(
        _key('memory-entry-o59'),
        600,
        scrollable: find
            .descendant(
              of: _key('memory-history-list'),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(
        host
            .ofType('memory_versions')
            .where((Map<String, dynamic> f) => f['before'] != null),
        hasLength(2),
      );
    });

    testWidgets('an entry: before and now, one fact back, then undo', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      await tap(tester, 'memory-open-history');
      await tap(tester, 'memory-entry-v9');
      expect(find.text('Anna lives in Lübeck.'), findsOneWidget);
      expect(find.text('Anna lives in Kiel.'), findsOneWidget);
      expect(find.text('The insurance is with HUK.'), findsOneWidget);
      await shot(tester, 'phone_entry');
      await tap(tester, 'memory-back-v9/people/anna.md|f20');
      expect(steps().single, containsPair('scope', 'fact'));
      expect(steps().single, containsPair('fact_id', 'f20'));
      expect(_key('memory-taken-v9/people/anna.md|f20'), findsOneWidget);
      expect(find.text('Taken back'), findsOneWidget);
      await shot(tester, 'phone_entry_taken_back');
      await tester.tap(find.text('Undo').last);
      await settle(tester);
      expect(steps().last, containsPair('scope', 'all'));
      expect(steps().last, containsPair('version', 'r6'));
      expect(_key('memory-back-v9/people/anna.md|f20'), findsOneWidget);
    });

    testWidgets('one topic of an entry, and all of it', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      await tap(tester, 'memory-open-history');
      await tap(tester, 'memory-entry-v9');
      await tap(tester, 'memory-back-v9/home/car.md');
      expect(steps().last, containsPair('scope', 'topic'));
      expect(steps().last, containsPair('path', 'home/car.md'));
      // The rows below it went back with it.
      expect(_key('memory-taken-v9/home/car.md|f2'), findsOneWidget);
      expect(_key('memory-back-v9/people/anna.md|f20'), findsOneWidget);
      await tap(tester, 'memory-back-v9');
      expect(steps().last, containsPair('scope', 'all'));
      expect(steps().last, containsPair('version', 'v9'));
    });

    testWidgets('the start of the history can not be taken back', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      await tap(tester, 'memory-open-history');
      await tap(tester, 'memory-entry-v0');
      expect(find.text('The user is allergic to nuts.'), findsOneWidget);
      expect(find.text('Take back'), findsNothing);
      expect(find.text('Take all of this back'), findsNothing);
    });

    testWidgets('a file line reads as a sentence', (WidgetTester tester) async {
      await pump(tester);
      await tap(tester, 'memory-open-history');
      await tap(tester, 'memory-entry-v5');
      expect(find.text('Works from home on Fridays.'), findsOneWidget);
      expect(find.text('About you'), findsOneWidget);
      expect(find.text('Take this back'), findsOneWidget);
    });

    testWidgets('something newer in the way: both show, the user decides', (
      WidgetTester tester,
    ) async {
      host.collisions = collision;
      await pump(tester);
      await tap(tester, 'memory-open-history');
      await tap(tester, 'memory-entry-v9');
      await tap(tester, 'memory-back-v9/people/anna.md|f20');
      expect(_key('memory-collision'), findsOneWidget);
      expect(find.text('Anna lives in Hamburg.'), findsOneWidget);
      await shot(tester, 'phone_collision');
      await tap(tester, 'memory-collision-now');
      expect(steps(), hasLength(1));
      expect(find.text('Nothing was changed.'), findsOneWidget);
      await tap(tester, 'memory-back-v9/people/anna.md|f20');
      await tap(tester, 'memory-collision-then');
      expect(steps(), hasLength(3));
      expect(steps().last, containsPair('force', true));
      expect(find.text('Taken back.'), findsOneWidget);
    });

    testWidgets('back to a day: preview first, then yes', (
      WidgetTester tester,
    ) async {
      host.restoreChanges = <Map<String, dynamic>>[
        <String, dynamic>{
          'path': 'people/anna.md',
          'title': 'Anna',
          'kind': 'changed',
          'fact_id': 'f20',
          'before': 'Anna lives in Kiel.',
          'after': 'Anna lives in Lübeck.',
        },
        <String, dynamic>{
          'path': 'home/car.md',
          'title': 'Car',
          'kind': 'removed',
          'fact_id': 'f2',
          'before': 'The insurance is with Allianz.',
        },
        <String, dynamic>{
          'path': 'home/car.md',
          'title': 'Car',
          'kind': 'added',
          'fact_id': 'f5',
          'after': 'The insurance is with HUK.',
        },
      ];
      await pump(tester);
      await tap(tester, 'memory-open-history');
      await tap(tester, 'memory-day-back-v7');
      expect(steps().single, containsPair('dry_run', true));
      expect(steps().single, containsPair('to', 'at'));
      expect(find.text('Go back to yesterday?'), findsOneWidget);
      expect(find.text('Goes away'), findsOneWidget);
      expect(find.text('Comes back'), findsOneWidget);
      await shot(tester, 'phone_day');
      await tap(tester, 'memory-day-cancel');
      expect(steps(), hasLength(1));
      await tap(tester, 'memory-day-back-v7');
      await tap(tester, 'memory-day-yes');
      expect(steps().last, isNot(contains('dry_run')));
      expect(steps().last, containsPair('version', 'v7'));
      expect(steps().last, containsPair('scope', 'all'));
      expect(
        find.text('Your memory is back as it was that day.'),
        findsOneWidget,
      );
      // The step itself is the newest entry now.
      expect(find.text('Took changes back'), findsOneWidget);
    });

    testWidgets('back to a day that changes nothing', (
      WidgetTester tester,
    ) async {
      host.restoreChanges = <Map<String, dynamic>>[];
      await pump(tester);
      await tap(tester, 'memory-open-history');
      await tap(tester, 'memory-day-back-v7');
      expect(_key('memory-day-yes'), findsNothing);
      expect(find.textContaining('already like that'), findsOneWidget);
    });

    testWidgets('a refused step says why', (WidgetTester tester) async {
      host.refuse['memory_restore'] = 'The file is locked.';
      await pump(tester);
      await tap(tester, 'memory-open-history');
      await tap(tester, 'memory-entry-v8');
      await tap(tester, 'memory-back-v8');
      expect(find.text('The file is locked.'), findsOneWidget);
      expect(_key('memory-back-v8'), findsOneWidget);
    });

    testWidgets('one topic: only its entries, no way back for all', (
      WidgetTester tester,
    ) async {
      await pump(tester);
      await tap(tester, 'memory-topic-tile-people/anna.md');
      host.pages['people/anna.md'] = <String, dynamic>{
        'path': 'people/anna.md',
        'title': 'Anna',
        'facts': <Map<String, dynamic>>[],
        'history': <Map<String, dynamic>>[],
      };
      await tap(tester, 'memory-open-history');
      expect(find.text('History: Anna'), findsOneWidget);
      expect(_key('memory-entry-v9'), findsOneWidget);
      expect(_key('memory-entry-v8'), findsNothing);
      expect(find.text('Go back to this day'), findsNothing);
      await tap(tester, 'memory-entry-v9');
      expect(find.text('Anna lives in Kiel.'), findsOneWidget);
      expect(find.text('The insurance is with HUK.'), findsNothing);
      await tap(tester, 'memory-back-v9');
      expect(steps().single, containsPair('scope', 'topic'));
      expect(steps().single, containsPair('path', 'people/anna.md'));
    });

    testWidgets('German, 360 px, large text', (WidgetTester tester) async {
      await pump(
        tester,
        size: const Size(360, 780),
        textScale: 1.3,
        locale: const Locale('de'),
      );
      await tap(tester, 'memory-open-history');
      expect(find.text('Heute'), findsOneWidget);
      await shot(tester, 'phone_small_german_list');
      await tap(tester, 'memory-entry-v9');
      await shot(tester, 'phone_small_german_entry');
      // `pageBack` looks for the English tooltip.
      tester.state<NavigatorState>(find.byType(Navigator).last).pop();
      await settle(tester);
      await tap(tester, 'memory-day-back-v7');
      expect(find.text('Zurück zu gestern?'), findsOneWidget);
      await shot(tester, 'phone_small_german_day');
    });
  });

  group('desktop', () {
    testWidgets('list left, the newest entry open right', (
      WidgetTester tester,
    ) async {
      await pump(tester, size: _desktop);
      await shot(tester, 'desktop_memory');
      await tap(tester, 'memory-open-history');
      expect(_key('memory-entry-view-v9'), findsOneWidget);
      await shot(tester, 'desktop_history');
      await tap(tester, 'memory-entry-v6');
      expect(_key('memory-entry-view-v6'), findsOneWidget);
      expect(_key('memory-entry-v9'), findsOneWidget);
      expect(
        tester.getRect(_key('memory-entry-view-v6')).left,
        greaterThan(tester.getRect(_key('memory-entry-v6')).right),
      );
      await tap(tester, 'memory-back-v6');
      expect(_key('memory-taken-v6'), findsOneWidget);
      await shot(tester, 'desktop_taken_back');
    });

    testWidgets('a dialog for the day, a large entry scrolls', (
      WidgetTester tester,
    ) async {
      await pump(tester, size: _desktop);
      await tap(tester, 'memory-open-history');
      await tap(tester, 'memory-entry-v7');
      expect(find.text('Statement number 0 from the file.'), findsOneWidget);
      await tap(tester, 'memory-day-back-v5');
      await shot(tester, 'desktop_day');
      expect(_key('memory-day-preview'), findsOneWidget);
    });

    testWidgets('a topic pane has its own history button', (
      WidgetTester tester,
    ) async {
      await pump(tester, size: _desktop);
      await tap(tester, 'memory-topic-tile-home/car.md');
      await shot(tester, 'desktop_topic');
      await tap(tester, 'memory-topic-open-history');
      expect(find.text('History: Car'), findsOneWidget);
      expect(_key('memory-entry-v9'), findsOneWidget);
      expect(_key('memory-entry-v8'), findsNothing);
    });
  });
}
