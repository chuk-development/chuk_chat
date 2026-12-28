// The composer's model menu: Standard, the few picked models, how hard the
// model thinks, and the way to the model screen. Never the catalogue.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/chat/composer/composer_targets.dart';
import 'package:chuk_chat/features/chat/services/chat_mode_service.dart';
import 'package:chuk_chat/features/chat/services/chat_profile_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_cache_service.dart';
import 'package:chuk_chat/features/chat/widgets/chat_mode_selector.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/expressive/pill_geometry.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/icons/model_logo.dart';

import '../../../support/kv_cache_test_env.dart';
import '../../../helpers/icon_finder.dart';

// Fireworks levels, the common case in the composer.
const _fireworksLevels = <String>['none', 'low', 'high'];

Future<void> _pump(
  WidgetTester tester, {
  ChatMode mode = ChatMode.custom,
  ValueChanged<ChatMode>? onModeChanged,
  ValueChanged<String>? onModelSelected,
  Alignment alignment = Alignment.center,
  ThemeData? theme,
  String reasoningEffort = 'none',
  List<String> reasoningLevels = _fireworksLevels,
  ValueChanged<String>? onReasoningEffortChanged,
  VoidCallback? onOpenModelScreen,
  String? selectedModelId,
  String? modelLabel,
  List<ChatModelChoice> pickedModels = const <ChatModelChoice>[],
  String? standardDetail,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      // InkSparkle needs a shader the test backend does not have.
      theme: (theme ?? ThemeData()).copyWith(
        splashFactory: InkRipple.splashFactory,
      ),
      home: Scaffold(
        body: Align(
          alignment: alignment,
          child: ChatModeSelector(
            mode: mode,
            onModeChanged: onModeChanged ?? (_) {},
            onModelSelected: onModelSelected,
            reasoningEffort: reasoningEffort,
            reasoningLevels: reasoningLevels,
            onReasoningEffortChanged: onReasoningEffortChanged,
            onOpenModelScreen: onOpenModelScreen,
            selectedModelId: selectedModelId,
            modelLabel: modelLabel,
            pickedModels: pickedModels,
            standardDetail: standardDetail,
          ),
        ),
      ),
    ),
  );
}

Finder _checks() => find.byWidgetPredicate(
  (widget) => widget is HugeIcon && widget.icon == HugeIcons.tickBold,
);

void main() {
  group('mode semantics', () {
    test('a fresh install starts on standard', () {
      expect(ChatModeService.fallbackMode, ChatMode.standard);
    });

    test('each mode carries its own model, provider and reasoning', () {
      ChatProfileService.resetForTest();
      final standard = ChatModeService.defaultConfig(ChatMode.standard);
      expect(standard.modelId, ChatProfileService.standardModelId);
      expect(standard.providerSlug, 'profile:standard');
      expect(standard.reasoningEffort, 'low');

      final custom = ChatModeService.defaultConfig(ChatMode.custom);
      expect(custom.modelId, 'z-ai/glm-5.3-flash');
      expect(custom.providerSlug, 'fireworks/serverless');
      expect(custom.reasoningEffort, 'none');
    });

    test('an unknown stored value falls back instead of throwing', () {
      expect(ChatModeService.parse('fast'), ChatMode.standard);
      expect(ChatModeService.parse('thinking'), ChatMode.standard);
      expect(ChatModeService.parse('custom'), ChatMode.custom);
      expect(ChatModeService.parse('turbo'), ChatModeService.fallbackMode);
      expect(ChatModeService.parse(null), ChatModeService.fallbackMode);
    });

    test('labels and descriptions', () {
      expect(ChatModeSelector.labelFor(ChatMode.standard), 'Standard');
      expect(ChatModeSelector.labelFor(ChatMode.custom), 'Custom model');
      expect(
        ChatModeSelector.descriptionFor(ChatMode.standard),
        'Best value, picked by us',
      );
    });
  });

  group('mode persistence', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('a fresh install starts on the fallback mode', () async {
      expect(await ChatModeService.load(), ChatModeService.fallbackMode);
    });

    test('a saved mode comes back', () async {
      await ChatModeService.save(ChatMode.custom);
      expect(await ChatModeService.load(), ChatMode.custom);

      await ChatModeService.save(ChatMode.standard);
      expect(await ChatModeService.load(), ChatMode.standard);
    });
  });

  group('model display name', () {
    late Directory tempDir;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await useTempKvCache();
    });
    tearDown(() async => disposeTempKvCache(tempDir));

    test('resolves the human name of a cached model', () async {
      await ModelCacheService.saveAvailableModels([
        {'id': 'deepseek/deepseek-v4-flash', 'name': 'DeepSeek V4 Flash'},
        {'id': 'moonshotai/kimi-k3', 'name': 'Kimi K3'},
      ]);

      expect(
        await ModelCacheService.displayNameFor('deepseek/deepseek-v4-flash'),
        'DeepSeek V4 Flash',
      );
    });

    test('is null for an unknown id, an empty id or an empty cache', () async {
      expect(await ModelCacheService.displayNameFor('nope/nope'), isNull);
      expect(await ModelCacheService.displayNameFor(''), isNull);

      await ModelCacheService.saveAvailableModels([
        {'id': 'a/b', 'name': '   '},
      ]);
      expect(await ModelCacheService.displayNameFor('a/b'), isNull);
    });
  });

  group('composer menu', () {
    testWidgets('shows the current mode', (tester) async {
      await _pump(tester, mode: ChatMode.standard);

      expect(find.text('Standard'), findsOneWidget);
      expect(findIcon(Icons.bolt), findsOneWidget);
      expect(find.text('Custom model'), findsNothing);
    });

    testWidgets('opens with Standard and a link to the catalogue, current '
        'ticked', (tester) async {
      await _pump(
        tester,
        mode: ChatMode.standard,
        onModelSelected: (_) {},
        onOpenModelScreen: () {},
      );

      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();

      expect(find.text('Standard'), findsNWidgets(2)); // pill + menu row
      expect(find.text('More models'), findsOneWidget);
      expect(_checks(), findsOneWidget);
    });

    testWidgets('shows the standard detail line only when given', (
      tester,
    ) async {
      await _pump(
        tester,
        mode: ChatMode.standard,
        onOpenModelScreen: () {},
        standardDetail: 'DeepSeek V4.1 Flash',
      );
      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();
      expect(find.text('DeepSeek V4.1 Flash'), findsOneWidget);
    });

    testWidgets('has no detail line without standardDetail', (tester) async {
      await _pump(tester, mode: ChatMode.standard, onOpenModelScreen: () {});
      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();
      expect(find.text('Reasoning'), findsNothing);
    });

    testWidgets('picking Standard from Custom reports it once', (tester) async {
      final picked = <ChatMode>[];
      await _pump(
        tester,
        mode: ChatMode.custom,
        onModeChanged: picked.add,
        onOpenModelScreen: () {},
      );

      await tester.tap(find.text('Custom model'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();

      expect(picked, [ChatMode.standard]);
    });

    testWidgets('picking the mode already active changes nothing', (
      tester,
    ) async {
      final picked = <ChatMode>[];
      await _pump(
        tester,
        mode: ChatMode.standard,
        onModeChanged: picked.add,
        onOpenModelScreen: () {},
      );

      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Standard').last);
      await tester.pumpAndSettle();

      expect(picked, isEmpty);
    });

    testWidgets('Standard does not invent a custom row for an unpicked model', (
      tester,
    ) async {
      await _pump(
        tester,
        mode: ChatMode.standard,
        selectedModelId: 'deepseek/deepseek-v4-flash',
        modelLabel: 'DeepSeek: V4 Flash',
        onModelSelected: (_) {},
      );

      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();
      expect(find.text('V4 Flash'), findsNothing);
    });

    testWidgets('Custom shows the active model even before preferences load', (
      tester,
    ) async {
      await _pump(
        tester,
        mode: ChatMode.custom,
        selectedModelId: 'deepseek/deepseek-v4-flash',
        modelLabel: 'DeepSeek: V4 Flash',
        onModelSelected: (_) {},
      );

      await tester.tap(find.byType(ChatModeSelector));
      await tester.pumpAndSettle();
      expect(find.text('V4 Flash'), findsNWidgets(2));
      expect(find.text('Choose model'), findsNothing);
    });

    testWidgets('with no deeper handlers there is no opener row', (
      tester,
    ) async {
      await _pump(tester, mode: ChatMode.standard);

      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();

      expect(find.text('Choose model'), findsNothing);
    });
  });

  group('model choices and options', () {
    testWidgets('lists the picked models and reports the pick', (tester) async {
      final picked = <String>[];
      await _pump(
        tester,
        mode: ChatMode.standard,
        // No reasoning handler here, to keep this menu about models only.
        reasoningLevels: const ['none'],
        selectedModelId: 'deepseek/deepseek-v4-flash',
        modelLabel: 'DeepSeek: V4 Flash',
        pickedModels: const [
          ChatModelChoice(
            id: 'deepseek/deepseek-v4-flash',
            name: 'DeepSeek: V4 Flash',
          ),
          ChatModelChoice(id: 'moonshotai/kimi-k3', name: 'Moonshot: Kimi K3'),
        ],
        onModelSelected: picked.add,
        onOpenModelScreen: () {},
      );

      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();

      expect(find.text('Kimi K3'), findsOneWidget);
      await tester.ensureVisible(find.text('Kimi K3'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kimi K3'));
      await tester.pumpAndSettle();
      expect(picked, ['moonshotai/kimi-k3']);
    });

    testWidgets(
      'each model row carries its lab logo, an unknown lab its initial',
      (tester) async {
        await _pump(
          tester,
          mode: ChatMode.custom,
          alignment: Alignment.topLeft,
          reasoningLevels: const ['none'],
          selectedModelId: 'deepseek/deepseek-v4-flash',
          modelLabel: 'DeepSeek: V4 Flash',
          pickedModels: const [
            ChatModelChoice(
              id: 'deepseek/deepseek-v4-flash',
              name: 'DeepSeek: V4 Flash',
            ),
            ChatModelChoice(
              id: 'moonshotai/kimi-k3',
              name: 'Moonshot: Kimi K3',
            ),
            ChatModelChoice(id: 'acme/foo-1', name: 'Acme: Foo 1'),
          ],
          onModelSelected: (_) {},
          onOpenModelScreen: () {},
        );

        await tester.tap(find.text('V4 Flash')); // the pill
        await tester.pumpAndSettle();

        Finder rowOf(String label) => find
            .ancestor(of: find.text(label).last, matching: find.byType(Row))
            .first;
        Finder logoIn(String label) =>
            find.descendant(of: rowOf(label), matching: find.byType(ModelLogo));
        // The logo's own picture; the tick on the chosen row is one too.
        Finder pictureIn(String label) => find.descendant(
          of: logoIn(label),
          matching: find.byType(SvgPicture),
        );

        // A known lab draws its logo, tinted like the row's name: full for
        // the model in use, a step back for the rest.
        for (final label in const ['V4 Flash', 'Kimi K3']) {
          expect(logoIn(label), findsOneWidget, reason: label);
          expect(pictureIn(label), findsOneWidget, reason: label);
          final Color? nameColor = tester
              .widget<Text>(
                find.descendant(of: rowOf(label), matching: find.text(label)),
              )
              .style
              ?.color;
          expect(
            tester.widget<SvgPicture>(pictureIn(label)).colorFilter,
            ColorFilter.mode(nameColor!, BlendMode.srcIn),
            reason: label,
          );
        }

        // An unknown lab shows its initial in the same round tile.
        expect(logoIn('Foo 1'), findsNothing);
        expect(
          find.descendant(of: rowOf('Foo 1'), matching: find.text('A')),
          findsOneWidget,
        );

        // So every name starts at the same x, and lines up with the row
        // below that carries an icon.
        final double nameX = tester.getTopLeft(find.text('Kimi K3')).dx;
        expect(tester.getTopLeft(find.text('Foo 1')).dx, nameX);
        expect(tester.getTopLeft(find.text('V4 Flash').last).dx, nameX);
        expect(tester.getTopLeft(find.text('More models')).dx, nameX);
      },
    );

    testWidgets('the footer reaches the full model screen', (tester) async {
      var opened = 0;
      await _pump(
        tester,
        mode: ChatMode.standard,
        reasoningLevels: const ['none'],
        selectedModelId: 'a/b',
        modelLabel: 'Model B',
        pickedModels: const [ChatModelChoice(id: 'a/b', name: 'Model B')],
        onModelSelected: (_) {},
        onOpenModelScreen: () => opened++,
      );

      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();
      expect(find.text('More models'), findsOneWidget);
      await tester.tap(find.text('More models'));
      await tester.pumpAndSettle();
      expect(opened, 1);
    });

    testWidgets('with nothing picked the catalogue stays available', (
      tester,
    ) async {
      var opened = 0;
      await _pump(
        tester,
        mode: ChatMode.standard,
        reasoningLevels: const ['none'], // off only → no reasoning choice
        modelLabel: 'Model B',
        onModelSelected: (_) {},
        onOpenModelScreen: () => opened++,
      );

      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('More models'));
      await tester.pumpAndSettle();

      expect(opened, 1);
    });
  });

  group('a short menu (CHAT-448)', () {
    testWidgets('lists four picked models at most, the last custom one '
        'first', (tester) async {
      await _pump(
        tester,
        mode: ChatMode.custom,
        selectedModelId: 'lab/9',
        modelLabel: 'Model 9',
        pickedModels: [
          for (var i = 0; i < 12; i++)
            ChatModelChoice(id: 'lab/$i', name: 'Model $i'),
        ],
        onModelSelected: (_) {},
        onOpenModelScreen: () {},
      );
      await tester.tap(find.byType(ChatModeSelector));
      await tester.pumpAndSettle();
      final Finder rows = find.byType(ComposerPanelRow);
      final labels = [
        for (final row in tester.widgetList<ComposerPanelRow>(rows)) row.label,
      ];
      expect(labels, [
        'Standard',
        'Model 9',
        'Model 0',
        'Model 1',
        'Model 2',
        'More models',
      ]);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('the thinking level is one tap and the menu stays open', (
      tester,
    ) async {
      final changed = <String>[];
      await _pump(
        tester,
        mode: ChatMode.standard,
        reasoningEffort: 'high',
        onReasoningEffortChanged: changed.add,
        onOpenModelScreen: () {},
      );
      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();
      expect(find.text('Medium'), findsNothing);
      await tester.tap(find.text('High').last); // already on
      await tester.tap(find.text('Low'));
      await tester.pumpAndSettle();
      expect(changed, ['low']);
      expect(find.text('More models'), findsOneWidget);
    });

    testWidgets('the pill says how hard the model thinks', (tester) async {
      await _pump(tester, mode: ChatMode.standard, reasoningEffort: 'high');
      expect(find.text('High'), findsOneWidget);
      await _pump(tester, mode: ChatMode.standard);
      expect(find.text('Off'), findsNothing);
    });

    testWidgets('the drop-down is exactly as high as it says', (tester) async {
      await _pump(
        tester,
        mode: ChatMode.standard,
        alignment: Alignment.topLeft,
        standardDetail: 'DeepSeek V4.1 Flash',
        reasoningEffort: 'low',
        pickedModels: const [ChatModelChoice(id: 'a/b', name: 'B')],
        onModelSelected: (_) {},
        onReasoningEffortChanged: (_) {},
        onOpenModelScreen: () {},
      );
      await tester.tap(find.byType(ChatModeSelector));
      await tester.pumpAndSettle();
      // Standard with its detail, one model, thinking, more models.
      expect(
        tester.getSize(find.byType(ComposerPanelBody)).height,
        16 + 50 + 40 + (13 + 26 + PillGeometry.filterTapHeight) + (13 + 40),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  });

  group('the phone menu clears the composer', () {
    testWidgets('opens fully above the composer box, not over its text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(412, 892);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final frame = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Container(
                  key: frame,
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        height: 72,
                        child: Text('Ask me anything'),
                      ),
                      Row(
                        children: [
                          const SizedBox(width: 48),
                          ChatModeSelector(
                            mode: ChatMode.standard,
                            onModeChanged: (_) {},
                            onModelSelected: (_) {},
                            onOpenModelScreen: () {},
                            menuAbove: frame,
                            pickedModels: [
                              for (var i = 0; i < 20; i++)
                                ChatModelChoice(id: 'lab/$i', name: 'M $i'),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(ChatModeSelector));
      await tester.pumpAndSettle();

      final Rect box = tester.getRect(find.byKey(frame));
      final Rect foot = tester.getRect(
        find
            .ancestor(
              of: find.text('More models'),
              matching: find.byType(StateSurface),
            )
            .first,
      );
      expect(foot.bottom, lessThan(box.top));
      // As wide as the composer it belongs to.
      final Rect menu = tester.getRect(find.byType(ComposerPanelBody));
      expect(menu.left, box.left);
      expect(menu.width, box.width);
      expect(tester.takeException(), isNull);
    });
  });

  group('a model id the catalogue does not know', () {
    test('reads as a name, not as a slug', () {
      expect(prettyModelId('deepseek/deepseek-v4-pro'), 'Deepseek v4 Pro');
      expect(prettyModelId('openai/gpt-oss-120b'), 'GPT OSS 120b');
      expect(prettyModelId('moonshotai/kimi-k3'), 'Kimi K3');
    });

    test('an id with nothing in it is handed back unchanged', () {
      expect(prettyModelId(''), '');
      expect(prettyModelId('/'), '/');
    });
  });
}
