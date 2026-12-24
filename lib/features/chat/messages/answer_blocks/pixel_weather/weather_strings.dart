// The words on the pixel card: condition names, hour labels, sun times.

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_data.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_mood.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';

/// The strings, also when a test mounts the card without the delegate.
AppLocalizations weatherStrings(BuildContext context) =>
    AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));

/// Whether hours read "7 am" (true) or "07:00" (false) here.
bool uses12h(BuildContext context) {
  if (MediaQuery.maybeAlwaysUse24HourFormatOf(context) ?? false) return false;
  final Locale? locale = Localizations.maybeLocaleOf(context);
  final String tag = locale?.toLanguageTag() ?? 'en';
  try {
    return DateFormat.jm(tag).pattern?.contains('a') ?? (tag.startsWith('en'));
  } on Object {
    return locale == null || locale.languageCode == 'en';
  }
}

/// "7 am", "Noon", "12 am" or "07:00".
String hourLabel(AppLocalizations l, int hour, {required bool h12}) {
  final int h = hour % 24;
  if (!h12) return '${h.toString().padLeft(2, '0')}:00';
  if (h == 12) return l.pxwNoon;
  final int v = h % 12 == 0 ? 12 : h % 12;
  return '$v ${h < 12 ? 'am' : 'pm'}';
}

/// "8:02 pm" or "20:02".
String clockLabel(DayHours t, {required bool h12}) {
  final int total = (t * 60).round() % (24 * 60);
  final int h = total ~/ 60;
  final int m = total % 60;
  final String mm = m.toString().padLeft(2, '0');
  if (!h12) return '${h.toString().padLeft(2, '0')}:$mm';
  final int v = h % 12 == 0 ? 12 : h % 12;
  return '$v:$mm ${h < 12 ? 'am' : 'pm'}';
}

/// The short name of a code in a phase ("Sunny", "Clear night", ...).
String conditionName(
  AppLocalizations l,
  int code,
  DayPhase phase, {
  bool cloudingOver = false,
}) {
  final WeatherKind kind = kindForCode(code);
  final bool dark = isDark(phase);
  switch (kind) {
    case WeatherKind.clear:
      if (dark) return l.pxwClearNight;
      if (phase == DayPhase.dawn) return l.pxwMorningMist;
      if (phase == DayPhase.golden) return l.pxwBrightSpells;
      return l.pxwSunny;
    case WeatherKind.partlyCloudy:
      if (cloudingOver) return l.pxwCloudingOver;
      if (phase == DayPhase.golden) return l.pxwBrightSpells;
      if (phase == DayPhase.dawn) return l.pxwMorningMist;
      return l.pxwPartlyCloudy;
    case WeatherKind.overcast:
      return l.pxwOvercast;
    case WeatherKind.fog:
      return l.pxwFog;
    case WeatherKind.drizzle:
      return l.pxwDrizzle;
    case WeatherKind.rain:
      return l.pxwRain;
    case WeatherKind.heavyRain:
      return l.pxwHeavyRain;
    case WeatherKind.snow:
      return l.pxwSnow;
    case WeatherKind.thunder:
      return l.pxwThunderstorm;
  }
}
