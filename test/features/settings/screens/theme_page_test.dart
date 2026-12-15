// Renders ThemePage to prove the preset dropdown, contrast slider and
// font pickers build without errors, and that selecting a preset drives the
// shell-config setters.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/app/shell/app_shell_config.dart';
import 'package:chuk_chat/features/settings/screens/theme_page.dart';
import 'package:chuk_chat/shared/theme/theme_presets.dart';

class _State {
  Brightness themeMode = Brightness.dark;
  Color accent = kDefaultAccentColor;
  Color iconFg = kDefaultIconFgColor;
  Color bg = kDefaultBgColor;
  double contrast = kDefaultContrast;
  String uiFont = kDefaultUiFontFamily;
  String chatFont = kDefaultChatFontFamily;
  bool dynamicColor = false;
}

AppShellConfig _config(_State s) => AppShellConfig(
  currentThemeMode: s.themeMode,
  currentAccentColor: s.accent,
  currentIconFgColor: s.iconFg,
  currentBgColor: s.bg,
  setThemeMode: (m) => s.themeMode = m,
  setAccentColor: (c) => s.accent = c,
  setIconFgColor: (c) => s.iconFg = c,
  setBgColor: (c) => s.bg = c,
  dynamicColorEnabled: s.dynamicColor,
  setDynamicColorEnabled: (v) async => s.dynamicColor = v,
  contrast: s.contrast,
  setContrast: (v) async => s.contrast = v,
  uiFontFamily: s.uiFont,
  setUiFontFamily: (v) async => s.uiFont = v,
  showReasoningTokens: false,
  setShowReasoningTokens: (_) {},
  showModelInfo: false,
  setShowModelInfo: (_) {},
  showTps: false,
  setShowTps: (_) {},
  autoSendVoiceTranscription: false,
  setAutoSendVoiceTranscription: (_) {},
  imageGenEnabled: false,
  setImageGenEnabled: (_) {},
  imageGenDefaultSize: 'landscape_4_3',
  setImageGenDefaultSize: (_) {},
  imageGenCustomWidth: 1024,
  setImageGenCustomWidth: (_) {},
  imageGenCustomHeight: 768,
  setImageGenCustomHeight: (_) {},
  imageGenUseCustomSize: false,
  setImageGenUseCustomSize: (_) {},
  includeRecentImagesInHistory: true,
  setIncludeRecentImagesInHistory: (_) {},
  includeAllImagesInHistory: false,
  setIncludeAllImagesInHistory: (_) {},
  includeReasoningInHistory: false,
  setIncludeReasoningInHistory: (_) {},
  includeToolResultsInHistory: true,
  setIncludeToolResultsInHistory: (_) {},
  toolCallingEnabled: true,
  setToolCallingEnabled: (_) {},
  toolDiscoveryMode: true,
  setToolDiscoveryMode: (_) {},
  showToolCalls: true,
  setShowToolCalls: (_) {},
  uiLocale: 'en',
  setUiLocale: (_) {},
  chatFontSize: kDefaultChatFontSize,
  setChatFontSize: (_) {},
  chatFontFamily: s.chatFont,
  setChatFontFamily: (v) => s.chatFont = v,
  uiScale: kDefaultUiScale,
  setUiScale: (_) async {},
);

Widget _host(AppShellConfig config) => MaterialApp(
  localizationsDelegates: const [AppLocalizations.delegate],
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  home: ThemePage(config: config),
);

void main() {
  testWidgets('renders the preset, contrast and font controls', (tester) async {
    // Tall viewport so the whole lazy ListView is built in one pass.
    tester.view.physicalSize = const Size(400, 5000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_host(_config(_State())));
    await tester.pumpAndSettle();

    expect(find.text('Presets'), findsOneWidget); // section header
    // Contrast, the extra colours and the fonts sit in the closed
    // "Advanced" fold (bead chuk_chat-pjom); one tap opens it.
    expect(find.text('Contrast'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('settings_advanced')));
    await tester.pumpAndSettle();
    expect(find.text('Contrast'), findsOneWidget);
    expect(find.text('Fonts'), findsOneWidget);
    expect(find.text('Interface font'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget); // the contrast slider
  });

  testWidgets('has no layout overflow at a narrow width', (tester) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_host(_config(_State())));
    await tester.pumpAndSettle();

    // Open the "Advanced" fold and drive the list to its end, so every lower
    // card is laid out and would report an overflow if one existed.
    final Finder toggle = find.byKey(const ValueKey('settings_advanced'));
    final Finder page = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(toggle, 300, scrollable: page);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Chat font'),
      300,
      scrollable: page,
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  // One page for both builds: upstream's Material dropdown, and the pick
  // lands in the config.
  for (final bool agents in <bool>[true, false]) {
    testWidgets('picking a preset from the dropdown applies it to the config'
        '${agents ? '' : ' (FEATURE_AGENTS off)'}', (tester) async {
      debugAgentsChatCoreOverride = agents;
      addTearDown(() => debugAgentsChatCoreOverride = null);
      final state = _State();
      await tester.pumpWidget(_host(_config(state)));
      await tester.pumpAndSettle();

      // Open the preset dropdown and pick GitHub. The page starts in the default
      // dark mode, so it applies GitHub's dark variant. The menu is scrollable,
      // so scroll the item into view before tapping it.
      final github = kThemePresets.firstWhere((p) => p.name == 'GitHub');
      final v = github.dark; // default brightness is dark
      await tester.tap(find.byType(DropdownButton<ThemePreset>));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('GitHub'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('GitHub').last);
      await tester.pumpAndSettle();

      expect(state.themeMode, Brightness.dark);
      expect(state.accent, v.accent);
      expect(state.iconFg, v.iconFg);
      expect(state.bg, v.bg);
      expect(state.contrast, v.contrast);
      // A pack never changes the font.
      expect(state.uiFont, kDefaultUiFontFamily);

      // "Reset to default" brings the default pack (Plane) back.
      final reset = find.byKey(const ValueKey('theme_reset_default'));
      // The row sits right under the preset picker; scroll the page back to
      // the top so the app bar does not cover it.
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 600));
      await tester.pumpAndSettle();
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(state.accent, kDefaultAccentColor);
      expect(state.iconFg, kDefaultIconFgColor);
      expect(state.bg, kDefaultBgColor);
      expect(state.contrast, kDefaultContrast);
    });
  }
}
