// lib/features/home/widgets/home_theme.dart
//
// The app theme as CSS for the Home page (docs/HOME_HTML.md §4).

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/dashboard/widgets/dashboard_card.dart'
    show dashboardCardFill;
import 'package:chuk_chat/features/home/render/home_page_html.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';

/// [c] as a CSS colour.
String cssColor(Color c) {
  final int argb = c.toARGB32();
  final int a = (argb >> 24) & 0xff;
  final String hex = (argb & 0xffffff).toRadixString(16).padLeft(6, '0');
  if (a == 0xff) return '#$hex';
  final int r = (argb >> 16) & 0xff, g = (argb >> 8) & 0xff, b = argb & 0xff;
  return 'rgba($r,$g,$b,${(a / 255).toStringAsFixed(3)})';
}

/// The page colours and words for [context].
HomeTheme homeThemeOf(BuildContext context) {
  final ThemeData theme = Theme.of(context);
  final ColorScheme scheme = theme.colorScheme;
  final MaterialYouTokens m3 = theme.m3;
  final AppLocalizations? l = AppLocalizations.of(context);
  return HomeTheme(
    dark: theme.brightness == Brightness.dark,
    bg: cssColor(theme.scaffoldBackgroundColor),
    surface: cssColor(dashboardCardFill(theme)),
    surface2: cssColor(m3.surfaceContainerHighest),
    text: cssColor(scheme.onSurface),
    muted: cssColor(m3.onSurfaceVariant),
    accent: cssColor(scheme.primary),
    onAccent: cssColor(scheme.onPrimary),
    outline: cssColor(m3.outlineVariant),
    good: cssColor(m3.success),
    warn: cssColor(m3.warning),
    bad: cssColor(scheme.error),
    locale: Localizations.maybeLocaleOf(context)?.toLanguageTag() ?? 'en',
    greetings: l == null
        ? HomeTheme.light.greetings
        : <String>[
            l.dashGoodMorning,
            l.dashGoodAfternoon,
            l.dashGoodEvening,
            l.dashGoodNight,
          ],
    emptyTitle: l?.dashEmptyTitle ?? 'Your Home is empty',
    emptyBody:
        l?.homeEmptyBody ??
        'Ask in any chat, for example: put a push-up tracker on Home.',
  );
}

/// `phone` below 600 px, `desktop` from there on.
String homeDeviceFor(double width) => width < 600 ? 'phone' : 'desktop';
