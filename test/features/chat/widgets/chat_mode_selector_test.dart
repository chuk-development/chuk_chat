// Shared composer picker: mode, search, effort and the full catalogue.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/chat/services/chat_mode_service.dart';
import 'package:chuk_chat/features/chat/services/chat_profile_service.dart';
import 'package:chuk_chat/features/model_selection/services/model_cache_service.dart';
import 'package:chuk_chat/features/chat/widgets/chat_mode_selector.dart';
import 'package:chuk_chat/shared/components/state_surface.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/shared/icons/model_logo.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/shared/theme/theme_presets.dart';

import '../../../support/kv_cache_test_env.dart';
import '../../../helpers/icon_finder.dart';

// Fireworks levels, the common case in the composer.
const _fireworksLevels = <String>['none', 'low', 'high'];

Future<void> _pump(
  WidgetTester tester, {
  ChatMode mode = ChatMode.custom,
  ValueChanged<ChatMode>? onModeChanged,
  ValueChanged<String>? onModelSelected,
  void Function(String, String)? onModelWithEffort,
  Alignment alignment = Alignment.center,
  ThemeData? theme,
  String reasoningEffort = 'none',
  List<String> reasoningLevels = _fireworksLevels,
  ValueChanged<String>? onReasoningEffortChanged,
  VoidCallback? onOpenModelScreen,
  String? selectedModelId,
  String? modelLabel,
  List<ChatModelChoice> pickedModels = const <ChatModelChoice>[],
  List<ChatModelChoice> otherModels = const <ChatModelChoice>[],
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
            onModelWithEffort: onModelWithEffort,
            reasoningEffort: reasoningEffort,
            reasoningLevels: reasoningLevels,
            onReasoningEffortChanged: onReasoningEffortChanged,
            onOpenModelScreen: onOpenModelScreen,
            selectedModelId: selectedModelId,
            modelLabel: modelLabel,
            pickedModels: pickedModels,
            otherModels: otherModels,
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
      expect(find.text('Manage models'), findsOneWidget);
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

    testWidgets('keeps reasoning levels behind a settings button', (
      tester,
    ) async {
      await _pump(
        tester,
        mode: ChatMode.standard,
        onReasoningEffortChanged: (_) {},
      );

      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Reasoning · Standard'), findsOneWidget);
      expect(find.text('REASONING'), findsNothing);
      expect(find.text('Low'), findsNothing);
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
      expect(find.byType(TextField), findsOneWidget);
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

      await tester.tap(findIcon(Icons.tune).first);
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
    testWidgets(
      'model and effort share the sidebar check and regular aligned labels',
      (tester) async {
        await _pump(
          tester,
          alignment: Alignment.topLeft,
          theme: buildAppTheme(
            accent: kDefaultAccentColor,
            iconFg: kDefaultIconFgColor,
            bg: kDefaultBgColor,
            brightness: Brightness.dark,
            palette: kPlaneDarkPalette,
          ),
          selectedModelId: 'test/flash',
          modelLabel: 'Flash',
          reasoningLevels: const ['none', 'low', 'high', 'max'],
          onModelSelected: (_) {},
          onReasoningEffortChanged: (_) {},
        );
        await tester.tap(find.text('Flash'));
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.byType(TextField)).top,
          greaterThan(tester.getRect(find.byType(ChatModeSelector)).bottom),
        );
        final model = find.text('Flash').last;
        final modelRect = tester.getRect(
          find.ancestor(of: model, matching: find.byType(StateSurface)).first,
        );
        expect(modelRect.height, 38);
        await tester.tap(find.byTooltip('Reasoning · Flash'));
        await tester.pumpAndSettle();
        expect(_checks(), findsNWidgets(2));
        for (final check in tester.widgetList<HugeIcon>(_checks())) {
          expect(check.size, 19);
        }
        final off = find.text('Off').last;
        final nameStyle = tester.widget<Text>(model).style;
        expect(nameStyle?.fontWeight, FontWeight.w400);
        for (final label in [
          off,
          find.text('Low'),
          find.text('High'),
          find.text('Max'),
        ]) {
          final style = tester.widget<Text>(label).style;
          expect(style?.fontSize, nameStyle?.fontSize);
          expect(style?.fontWeight, nameStyle?.fontWeight);
          expect(tester.getTopLeft(label).dx, tester.getTopLeft(off).dx);
          final rect = tester.getRect(
            find.ancestor(of: label, matching: find.byType(StateSurface)).first,
          );
          expect(rect.height, modelRect.height);
        }
        expect(
          tester.getCenter(_checks().last).dx,
          greaterThan(tester.getTopRight(off).dx),
        );
        expect(
          tester.getTopLeft(find.text('Reasoning')).dy,
          greaterThanOrEqualTo(modelRect.top),
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('options only show supported levels and ignore a repeat', (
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
      for (final level in ['High', 'Low']) {
        await tester.tap(find.text('Standard'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Reasoning · Standard'));
        await tester.pumpAndSettle();
        expect(find.text('Reasoning'), findsOneWidget);
        expect(find.text('Off'), findsOneWidget);
        expect(find.text('Medium'), findsNothing);
        expect(find.text('Low'), findsOneWidget);
        await tester.tap(find.text(level).last);
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsNothing);
      }
      expect(changed, ['low']);
    });

    testWidgets(
      'desktop opens with search focused and reveals options on hover',
      (tester) async {
        await _pump(
          tester,
          mode: ChatMode.standard,
          alignment: Alignment.bottomRight,
          pickedModels: const [
            ChatModelChoice(id: 'test/flash', name: 'Flash'),
          ],
          onModelSelected: (_) {},
          onModelWithEffort: (_, _) {},
        );
        await tester.tap(find.text('Standard'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
        expect(find.byTooltip('Reasoning · Flash'), findsNothing);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer();
        await mouse.moveTo(tester.getCenter(find.text('Flash')));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Reasoning · Flash'));
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.text('High')).right,
          lessThan(tester.getRect(find.byType(TextField)).left),
        );
        await mouse.removePointer();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('the model and its own effort are picked together', (
      tester,
    ) async {
      final picked = <String>[];
      await _pump(
        tester,
        mode: ChatMode.standard,
        pickedModels: const [
          ChatModelChoice(
            id: 'test/kimi',
            name: 'Kimi K3',
            providerSlug: 'fireworks/serverless',
          ),
        ],
        onModelSelected: picked.add,
        onModelWithEffort: (id, level) => picked.add('$id/$level'),
      );
      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      await mouse.moveTo(tester.getCenter(find.text('Kimi K3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Reasoning · Kimi K3'));
      await tester.pumpAndSettle();
      expect(picked, isEmpty);
      await tester.tap(find.text('High'));
      await tester.pumpAndSettle();
      expect(picked, ['test/kimi/high']);
      await mouse.removePointer();
    });

    testWidgets(
      'search reaches past forty entries and handles no match and Enter',
      (tester) async {
        final picked = <String>[];
        await _pump(
          tester,
          mode: ChatMode.standard,
          alignment: Alignment.bottomRight,
          pickedModels: [
            for (var i = 0; i < 55; i++)
              ChatModelChoice(id: 'lab/id-$i', name: 'Lab: Model $i'),
          ],
          onModelSelected: picked.add,
          onOpenModelScreen: () {},
        );
        await tester.tap(find.text('Standard'));
        await tester.pumpAndSettle();
        final field = find.byType(TextField);
        final pill = tester.getRect(find.byType(ChatModeSelector));
        final footer = tester.getRect(find.text('Manage models'));
        final start = tester.getRect(field).top;
        expect(footer.bottom, lessThan(pill.top));
        expect(tester.getRect(field).right, lessThanOrEqualTo(pill.right));
        await tester.enterText(field, 'unknown');
        await tester.pumpAndSettle();
        expect(find.text('No matching models'), findsOneWidget);
        expect(tester.getRect(field).top, start);
        expect(find.text('Manage models'), findsOneWidget);
        await tester.enterText(field, ' LAB/ID-54 ');
        await tester.pumpAndSettle();
        expect(find.text('Model 54'), findsOneWidget);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(picked, ['lab/id-54']);
      },
    );

    testWidgets('a phone search keeps its footer above the keyboard', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(340, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pump(
        tester,
        mode: ChatMode.standard,
        alignment: Alignment.bottomLeft,
        pickedModels: [
          for (var i = 0; i < 12; i++)
            ChatModelChoice(id: 'lab/$i', name: 'Model $i'),
        ],
        onModelSelected: (_) {},
        onOpenModelScreen: () {},
      );
      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      tester.view.viewInsets = const FakeViewPadding(bottom: 340);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('Manage models')).bottom, lessThan(360));
      expect(tester.getRect(find.byType(TextField)).top, greaterThan(0));
      expect(tester.takeException(), isNull);
    });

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
        expect(tester.getTopLeft(find.text('Manage models')).dx, nameX);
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
      expect(find.text('Manage models'), findsOneWidget);
      await tester.tap(find.text('Manage models'));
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
      await tester.tap(find.text('Manage models'));
      await tester.pumpAndSettle();

      expect(opened, 1);
    });
  });

  group('the whole catalogue and the phone drop-up (CHAT-360)', () {
    testWidgets('lists every other model under All models and picks it', (
      tester,
    ) async {
      final picked = <String>[];
      await _pump(
        tester,
        mode: ChatMode.standard,
        alignment: Alignment.topLeft,
        reasoningLevels: const ['none'],
        pickedModels: const [
          ChatModelChoice(id: 'moonshotai/kimi-k3', name: 'Moonshot: Kimi K3'),
        ],
        otherModels: const [
          // Already picked: listed once, under Your models.
          ChatModelChoice(id: 'moonshotai/kimi-k3', name: 'Moonshot: Kimi K3'),
          ChatModelChoice(id: 'qwen/qwen3.8-27b', name: 'Qwen: Qwen3.8 27B'),
        ],
        onModelSelected: picked.add,
        onOpenModelScreen: () {},
      );
      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();

      expect(find.text('Your models'), findsOneWidget);
      expect(find.text('All models'), findsOneWidget);
      expect(find.text('Kimi K3'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Qwen3.8 27B')).dy,
        greaterThan(tester.getTopLeft(find.text('All models')).dy),
      );
      await tester.enterText(find.byType(TextField), 'qwen');
      await tester.pumpAndSettle();
      expect(find.text('Kimi K3'), findsNothing);
      await tester.tap(find.text('Qwen3.8 27B'));
      await tester.pumpAndSettle();
      expect(picked, ['qwen/qwen3.8-27b']);
    });

    testWidgets('a phone opens a compact drop-up with 48 dp rows', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(412, 892);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var opened = 0;
      await _pump(
        tester,
        mode: ChatMode.standard,
        alignment: Alignment.bottomRight,
        standardDetail: 'DeepSeek V4.1 Flash',
        reasoningEffort: 'low',
        pickedModels: [
          for (var i = 0; i < 4; i++)
            ChatModelChoice(id: 'lab/$i', name: 'Model $i'),
        ],
        otherModels: [
          for (var i = 4; i < 30; i++)
            ChatModelChoice(id: 'lab/$i', name: 'Model $i'),
        ],
        onModelSelected: (_) {},
        onReasoningEffortChanged: (_) {},
        onOpenModelScreen: () => opened++,
      );
      await tester.tap(find.text('Standard'));
      await tester.pumpAndSettle();

      // A drop-up at the pill, not a sheet (owner, CHAT-361).
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        tester.getRect(find.byType(TextField)).bottom,
        lessThan(tester.getRect(find.byType(ChatModeSelector)).top),
      );
      // The keyboard stays down until the field is tapped.
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isFalse,
      );
      for (final label in ['Standard', 'Model 0', 'Manage models']) {
        final rect = tester.getRect(
          find
              .ancestor(
                of: find.text(label).last,
                matching: find.byType(StateSurface),
              )
              .first,
        );
        expect(rect.height, inInclusiveRange(40, 48), reason: label);
      }
      // The level of the mode in use is on its row, as a dial.
      expect(find.byTooltip('Reasoning · Standard'), findsOneWidget);
      expect(find.text('Low'), findsOneWidget);

      // A search with the keyboard up keeps the foot above it.
      await tester.tap(find.byType(TextField));
      tester.view.viewInsets = const FakeViewPadding(bottom: 340);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.text('Manage models')).bottom,
        lessThan(892 - 340),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Manage models'));
      await tester.pumpAndSettle();
      expect(opened, 1);
    });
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
                            showLabel: false,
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
              of: find.text('Manage models'),
              matching: find.byType(StateSurface),
            )
            .first,
      );
      expect(foot.bottom, lessThan(box.top));
      // The search field is in the menu, above the composer as well.
      expect(tester.getRect(find.byType(TextField)).bottom, lessThan(box.top));
      // It stays at the pill's side of the screen.
      expect(
        tester.getRect(find.byType(TextField)).left,
        lessThan(tester.getRect(find.byType(ChatModeSelector)).right),
      );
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
