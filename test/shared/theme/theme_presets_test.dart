// Tests that a ThemePreset carries a light and a dark variant, that applying
// one routes to the right AppShellConfig setters for the chosen brightness,
// and that matches() recognises the applied look.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/app/shell/app_shell_config.dart';
import 'package:chuk_chat/shared/theme/theme_palette.dart';
import 'package:chuk_chat/shared/theme/theme_presets.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// Captures every setter call so a test can assert what a preset applied.
class _Recorder {
  Brightness? themeMode;
  Color? accent;
  Color? iconFg;
  Color? bg;
  double? contrast;
  String? uiFont;
  final List<bool> dynamicCalls = <bool>[];
}

AppShellConfig _config(
  _Recorder r, {
  Brightness currentThemeMode = Brightness.dark,
  Color currentAccent = kDefaultAccentColor,
  Color currentIconFg = kDefaultIconFgColor,
  Color currentBg = kDefaultBgColor,
  double currentContrast = kDefaultContrast,
  String currentUiFont = kDefaultUiFontFamily,
  bool dynamicColorEnabled = false,
}) {
  return AppShellConfig(
    currentThemeMode: currentThemeMode,
    currentAccentColor: currentAccent,
    currentIconFgColor: currentIconFg,
    currentBgColor: currentBg,
    setThemeMode: (m) => r.themeMode = m,
    setAccentColor: (c) => r.accent = c,
    setIconFgColor: (c) => r.iconFg = c,
    setBgColor: (c) => r.bg = c,
    dynamicColorEnabled: dynamicColorEnabled,
    setDynamicColorEnabled: (v) async => r.dynamicCalls.add(v),
    contrast: currentContrast,
    setContrast: (v) async => r.contrast = v,
    uiFontFamily: currentUiFont,
    setUiFontFamily: (v) async => r.uiFont = v,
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
    chatFontFamily: kDefaultChatFontFamily,
    setChatFontFamily: (_) {},
    uiScale: kDefaultUiScale,
    setUiScale: (_) async {},
  );
}

const _preset = ThemePreset(
  name: 'Test',
  light: ThemeVariant(
    accent: Color(0xFF112233),
    iconFg: Color(0xFF445566),
    bg: Color(0xFF778899),
    contrast: 0.7,
  ),
  dark: ThemeVariant(
    accent: Color(0xFFAABBCC),
    iconFg: Color(0xFFDDEEFF),
    bg: Color(0xFF101010),
    contrast: 0.3,
  ),
);

void main() {
  test(
    'kThemePresets is non-empty and Plane default matches the dark defaults',
    () {
      expect(kThemePresets, isNotEmpty);
      final plane = kThemePresets.first;
      expect(plane.name, 'Plane');
      expect(kDefaultThemePreset, same(plane));
      expect(plane.dark.accent, kDefaultAccentColor);
      expect(plane.dark.iconFg, kDefaultIconFgColor);
      expect(plane.dark.bg, kDefaultBgColor);
      // A light variant exists and differs from the dark one.
      expect(plane.light.bg, isNot(kDefaultBgColor));
      // The default look gets the exact palette.
      expect(
        paletteForLook(
          brightness: Brightness.dark,
          accent: kDefaultAccentColor,
          iconFg: kDefaultIconFgColor,
          bg: kDefaultBgColor,
          contrast: kDefaultContrast,
        ),
        same(kPlaneDarkPalette),
      );
    },
  );

  test('every variant has an in-range contrast', () {
    for (final p in kThemePresets) {
      for (final v in [p.light, p.dark]) {
        expect(v.contrast, inInclusiveRange(kMinContrast, kMaxContrast));
      }
    }
  });

  test('variantFor returns the look for the requested brightness', () {
    expect(_preset.variantFor(Brightness.light), same(_preset.light));
    expect(_preset.variantFor(Brightness.dark), same(_preset.dark));
  });

  test('matches() is true for its own variant and false across brightness', () {
    expect(
      _preset.matches(
        brightness: Brightness.light,
        accent: _preset.light.accent,
        iconFg: _preset.light.iconFg,
        bg: _preset.light.bg,
        contrast: _preset.light.contrast,
      ),
      isTrue,
    );
    // The light look does not match while the app is in dark mode.
    expect(
      _preset.matches(
        brightness: Brightness.dark,
        accent: _preset.light.accent,
        iconFg: _preset.light.iconFg,
        bg: _preset.light.bg,
        contrast: _preset.light.contrast,
      ),
      isFalse,
    );
  });

  test('applyTo routes the chosen brightness variant to every setter', () {
    final r = _Recorder();
    _preset.applyTo(_config(r), Brightness.light);

    expect(r.themeMode, Brightness.light);
    expect(r.accent, const Color(0xFF112233));
    expect(r.iconFg, const Color(0xFF445566));
    expect(r.bg, const Color(0xFF778899));
    expect(r.contrast, 0.7);
    // A pack never sets a font: colour and font are separate choices.
    expect(r.uiFont, isNull);

    final r2 = _Recorder();
    _preset.applyTo(_config(r2), Brightness.dark);
    expect(r2.themeMode, Brightness.dark);
    expect(r2.accent, const Color(0xFFAABBCC));
    expect(r2.bg, const Color(0xFF101010));
    expect(r2.contrast, 0.3);
  });

  test(
    'applyTo always disables dynamic colour, regardless of the snapshot',
    () {
      final rOn = _Recorder();
      _preset.applyTo(_config(rOn, dynamicColorEnabled: true), Brightness.dark);
      expect(rOn.dynamicCalls, [false]);

      final rOff = _Recorder();
      _preset.applyTo(
        _config(rOff, dynamicColorEnabled: false),
        Brightness.dark,
      );
      expect(rOff.dynamicCalls, [false]);
    },
  );

  group('Plane pack', () {
    final plane = kThemePresets.firstWhere((p) => p.name == 'Plane');
    ThemePalette? lookup({double contrast = kDefaultContrast}) =>
        paletteForLook(
          brightness: Brightness.dark,
          accent: plane.dark.accent,
          iconFg: plane.dark.iconFg,
          bg: plane.dark.bg,
          contrast: contrast,
        );

    test('the dark variant carries the exact Plane palette', () {
      expect(plane.dark.palette, same(kPlaneDarkPalette));
      expect(lookup(), same(kPlaneDarkPalette));
    });

    test('a moved contrast slider drops back to the derived ladder', () {
      expect(lookup(contrast: 0.8), isNull);
    });

    test('packs without a palette never get one', () {
      final aya = kThemePresets.firstWhere((p) => p.name == 'Aya');
      expect(
        paletteForLook(
          brightness: Brightness.dark,
          accent: aya.dark.accent,
          iconFg: aya.dark.iconFg,
          bg: aya.dark.bg,
          contrast: aya.dark.contrast,
        ),
        isNull,
      );
    });

    test('buildAppTheme uses the palette greys and the neutral selection', () {
      final theme = buildAppTheme(
        accent: plane.dark.accent,
        iconFg: plane.dark.iconFg,
        bg: plane.dark.bg,
        brightness: Brightness.dark,
        palette: kPlaneDarkPalette,
      );
      final m3 = theme.extension<MaterialYouTokens>()!;
      expect(theme.scaffoldBackgroundColor, const Color(0xFF141415));
      expect(theme.colorScheme.surfaceContainerLowest, const Color(0xFF0F0F10));
      expect(m3.surfaceContainerLow, const Color(0xFF181A1B));
      expect(m3.surfaceContainer, const Color(0xFF1D1F20));
      expect(m3.surfaceContainerHigh, const Color(0xFF222425));
      expect(m3.surfaceContainerHighest, const Color(0xFF2C2E30));
      expect(m3.selection, const Color(0xFF2B2B2C));
      expect(m3.selectedFill, const Color(0xFF45484A));
      expect(m3.onSelection, const Color(0xFFE4E6E7));
      // A grey accent gives no grey-under-white bubble: the bubble is a
      // raised surface (bg-layer-3) with the normal text and the quiet
      // outline (the grey accent at 80 % gave 2.4 : 1).
      expect(m3.userBubble, const Color(0xFF222425));
      expect(m3.onUserBubble, const Color(0xFFE4E6E7));
      expect(m3.userBubbleBorder, const Color(0xFF2C2E30));
      expect(
        contrastRatio(
          m3.onUserBubble,
          Color.alphaBlend(m3.userBubble, theme.scaffoldBackgroundColor),
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(theme.colorScheme.primary, const Color(0xFFAFB3B6));
    });

    test('the light Plane bubble is a raised surface with dark text', () {
      final ThemeVariant light = kDefaultThemePreset.light;
      final theme = buildAppTheme(
        accent: light.accent,
        iconFg: light.iconFg,
        bg: light.bg,
        contrast: light.contrast,
        brightness: Brightness.light,
      );
      final m3 = theme.extension<MaterialYouTokens>()!;
      expect(m3.onUserBubble, light.iconFg);
      expect(
        contrastRatio(
          m3.onUserBubble,
          Color.alphaBlend(m3.userBubble, theme.scaffoldBackgroundColor),
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(m3.userBubble, isNot(theme.scaffoldBackgroundColor));
    });

    test('a coloured accent keeps the accent bubble', () {
      final theme = buildAppTheme(
        accent: const Color(0xFF2F5EA8),
        iconFg: const Color(0xFF111111),
        bg: const Color(0xFFFFFFFF),
        brightness: Brightness.light,
      );
      final m3 = theme.extension<MaterialYouTokens>()!;
      expect(m3.userBubble, const Color(0xFF2F5EA8).withValues(alpha: .8));
    });

    test('without a palette the selection stays accent-tinted', () {
      final theme = buildAppTheme(
        accent: kDefaultAccentColor,
        iconFg: kDefaultIconFgColor,
        bg: kDefaultBgColor,
        brightness: Brightness.dark,
      );
      final m3 = theme.extension<MaterialYouTokens>()!;
      expect(
        m3.selection,
        Color.alphaBlend(
          kDefaultAccentColor.withValues(alpha: 0.20),
          m3.surfaceContainer,
        ),
      );
    });
  });
}
