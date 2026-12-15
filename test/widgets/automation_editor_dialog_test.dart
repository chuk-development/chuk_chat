// CHAT-259: the automation editor is a centred, wide dialog on a desktop
// window and a bottom sheet on the phone; its inputs are boxes, its labels
// are not cut.
//
// Writes PNGs of both shapes for a visual check when CHAT259_PNG=1:
//   CHAT259_PNG=1 flutter test test/widgets/automation_editor_dialog_test.dart
// Output: _scratch/chat259/*.png
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/automations/services/agents_automation.dart';
import 'package:chuk_chat/features/automations/services/automations_source.dart';
import 'package:chuk_chat/shared/theme/theme_presets.dart';
import 'package:chuk_chat/features/automations/widgets/automation_editor_sheet.dart';

import '../platform_specific/mobile/mobile_support.dart' show loadRealFonts;
import '../services/automations/automation_event_triggers_test.dart'
    show FakeEditController;

final bool _write = Platform.environment['CHAT259_PNG'] == '1';

const Size kDesktop = Size(1440, 900);
const Size kPhone = Size(390, 844);

AgentsAutomation _scheduleRow() =>
    AgentsAutomation.fromPayload(<String, dynamic>{
      'id': 'a1',
      'session_key': 'thread-1',
      'kind': 'schedule',
      'name': 'Fireworks LoRA-Check',
      'state': 'active',
      'spec': <String, dynamic>{'cron': '0 9 * * *'},
      'prompt':
          'Täglicher Fireworks-LoRA-Check. Führe `python3 '
          'fireworks/fireworks_training_check.py` aus (im Workspace) und '
          'bewerte das Ergebnis.',
      'notify': 'on_change',
      'next_fire_at': 1759700000.0,
    })!;

ThemeData _dark() => buildAppTheme(
  accent: kDefaultAccentColor,
  iconFg: kDefaultIconFgColor,
  bg: kDefaultBgColor,
  brightness: Brightness.dark,
  palette: kPlaneDarkPalette,
);

void main() {
  final AutomationsSource source = AutomationsSource.instance;

  setUpAll(() async {
    if (_write) await loadRealFonts();
  });

  setUp(() {
    source.reset();
    AgentsRelayLink.instance.reset();
    AgentsRelayLink.instance.bind(FakeEditController());
    source.attach();
  });

  tearDown(() {
    source.reset();
    AgentsRelayLink.instance.reset();
  });

  Future<void> open(
    WidgetTester tester,
    Size size, {
    AgentsAutomation? existing,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey<String>('shot'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _dark(),
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => Center(
                child: TextButton(
                  key: const ValueKey<String>('open'),
                  onPressed: () => showAutomationEditor(
                    context,
                    existing: existing,
                    sessionKey: existing == null ? 'thread-1' : null,
                    source: source,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('open')));
    await tester.pumpAndSettle();
  }

  Future<void> png(WidgetTester tester, String name) async {
    if (!_write) return;
    final RenderRepaintBoundary rb = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey<String>('shot')),
    );
    await tester.runAsync(() async {
      final ui.Image image = await rb.toImage(pixelRatio: 1);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final File out = File('_scratch/chat259/$name.png');
      out.parent.createSync(recursive: true);
      out.writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  /// No visible label of the form is cut with an ellipsis.
  void expectNothingCut(WidgetTester tester) {
    for (final String text in <String>[
      'Daily',
      'Weekdays',
      'Hours',
      'Custom',
      'This chat',
      'One new chat',
      'New chat each time',
      'Runs may set up automations',
      'Notify only when relevant',
    ]) {
      final Finder f = find.text(text);
      expect(f, findsOneWidget, reason: text);
      final RenderParagraph p = tester.renderObject<RenderParagraph>(f);
      expect(p.didExceedMaxLines, isFalse, reason: '"$text" is cut');
    }
  }

  testWidgets('desktop: a centred dialog, 600 to 680 px wide', (
    WidgetTester tester,
  ) async {
    await open(tester, kDesktop, existing: _scheduleRow());

    expect(
      find.byKey(const ValueKey<String>('automation-editor-dialog')),
      findsOneWidget,
    );
    expect(find.byType(BottomSheet), findsNothing);
    final Rect box = tester.getRect(
      find.byKey(const ValueKey<String>('agents-desktop-dialog-box')),
    );
    expect(box.width, greaterThanOrEqualTo(600));
    expect(box.width, lessThanOrEqualTo(kAutomationEditorDialogMaxWidth));
    expect(box.center.dx, closeTo(kDesktop.width / 2, 1));
    expect(box.height, lessThanOrEqualTo(kDesktop.height * 0.85 + 0.5));

    // Save sits at the bottom of the dialog, in reach without scrolling.
    final Rect save = tester.getRect(
      find.byKey(const ValueKey<String>('automation-save')),
    );
    expect(save.bottom, lessThanOrEqualTo(box.bottom));
    expect(save.bottom, greaterThan(box.bottom - 60));

    expectNothingCut(tester);

    // The prompt starts below the "Next run" line, with room between.
    final Rect next = tester.getRect(
      find.byKey(const ValueKey<String>('schedule-next-run')),
    );
    final Rect prompt = tester.getRect(
      find.byKey(const ValueKey<String>('automation-field-prompt')),
    );
    expect(prompt.top - next.bottom, greaterThanOrEqualTo(24));

    await png(tester, 'desktop_edit');
    await tester.drag(
      find.byKey(const ValueKey<String>('automation-field-prompt')),
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    await png(tester, 'desktop_edit_bottom');

    // The close button closes it.
    await tester.tap(
      find.byKey(const ValueKey<String>('automation-editor-close')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('automation-editor-dialog')),
      findsNothing,
    );
  });

  testWidgets('desktop: the new automation opens the same dialog', (
    WidgetTester tester,
  ) async {
    await open(tester, kDesktop);
    expect(
      find.byKey(const ValueKey<String>('automation-editor-dialog')),
      findsOneWidget,
    );
    expect(find.text('New automation'), findsOneWidget);
    expectNothingCut(tester);
    await png(tester, 'desktop_new');
  });

  testWidgets('phone: a bottom sheet, labels in full', (
    WidgetTester tester,
  ) async {
    await open(tester, kPhone, existing: _scheduleRow());
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('automation-editor-dialog')),
      findsNothing,
    );
    for (final String text in <String>[
      'Daily',
      'Weekdays',
      'Hours',
      'Custom',
    ]) {
      final RenderParagraph p = tester.renderObject<RenderParagraph>(
        find.text(text),
      );
      expect(p.didExceedMaxLines, isFalse, reason: '"$text" is cut');
    }
    await png(tester, 'phone_edit_top');
    // Scroll the body to the end: the switches and "Where runs go".
    await tester.drag(
      find.byKey(const ValueKey<String>('automation-field-prompt')),
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    for (final String text in <String>[
      'This chat',
      'One new chat',
      'New chat each time',
      'Runs may set up automations',
      'Notify only when relevant',
    ]) {
      final RenderParagraph p = tester.renderObject<RenderParagraph>(
        find.text(text),
      );
      expect(p.didExceedMaxLines, isFalse, reason: '"$text" is cut');
    }
    await png(tester, 'phone_edit_bottom');
  });
}
