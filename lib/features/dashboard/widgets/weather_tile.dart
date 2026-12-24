// Home weather: the chat's pixel landscape (pixel_weather/) as a Home tile.
// The phase comes from the clock ([WeatherTile.now]), the weather from the
// WMO code; the full-width tile adds the forecast days.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/daily_list.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_font.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_weather_card.dart'
    show shortPlace;
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/scene_renderer.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/scene_view.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_data.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_mood.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_strings.dart';
import 'package:chuk_chat/features/dashboard/services/dashboard_model.dart';
import 'package:chuk_chat/features/dashboard/widgets/dashboard_card.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';

/// The glyph for a WMO weather code (the header pill uses it).
HugeIconData weatherGlyph(int code) {
  if (code == 0) return HugeIcons.sun01;
  if (code == 1 || code == 2) return HugeIcons.sunCloud01;
  if (code == 3) return HugeIcons.cloud;
  if (code == 45 || code == 48) return HugeIcons.cloudFog;
  if (code >= 51 && code <= 57) return HugeIcons.cloudLittleRain;
  if (code >= 61 && code <= 67) return HugeIcons.cloudAngledRain;
  if ((code >= 71 && code <= 77) || code == 85 || code == 86) {
    return HugeIcons.cloudSnow;
  }
  if (code >= 80 && code <= 82) return HugeIcons.cloudAngledRain;
  if (code >= 95 && code <= 99) return HugeIcons.cloudAngledZap;
  return HugeIcons.sunCloud01;
}

/// The rows of the scene a tile shows (the sky top and the chart ground
/// are cut).
const int _tileTop = 2;
const int _tileBottom = 126;

class WeatherTile extends StatelessWidget {
  const WeatherTile({super.key, required this.weather, required this.now});

  final WeatherWidget weather;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppLocalizations l = dashboardStrings(context);
    final bool full = weather.size == DashboardSize.full;
    final String locale =
        Localizations.maybeLocaleOf(context)?.toLanguageTag() ?? 'en';
    final DayHours hours = now.hour + now.minute / 60;
    final DayPhase phase = phaseFor(hours, kDefaultSunrise, kDefaultSunset);
    final WeatherKind kind = kindForCode(weather.code);
    final Mood m = moodFor(phase, kind);
    final SceneSpec spec = SceneSpec(
      phase: phase,
      kind: kind,
      arc: skyArc(hours, kDefaultSunrise, kDefaultSunset),
      compact: !full,
    );
    final String place = weather.place.isNotEmpty
        ? shortPlace(weather.place)
        : weather.title;
    final String condition = weather.condition.isNotEmpty
        ? weather.condition
        : conditionName(l, weather.code, phase);
    final String when = dashboardRelativeTime(l, weather.updatedAt, now);
    final String footer = <String>[
      if (weather.by.isNotEmpty) weather.by,
      if (when.isNotEmpty) when,
    ].join(' · ');
    final bool fill = DashboardTileFill.of(context);
    final TextStyle base = theme.textTheme.bodyMedium ?? const TextStyle();

    // Laid out at one design width and scaled to fit (no LayoutBuilder:
    // Home rows measure their tiles' intrinsic height).
    final double w = full ? 400 : 200;
    final double u = w / kSceneW;
    final double fp = (full ? 1.15 : 1.5) * u;
    const int rows = _tileBottom - _tileTop;
    final Widget scene = AspectRatio(
      aspectRatio: kSceneW / rows,
      child: FittedBox(
        fit: BoxFit.fill,
        child: SizedBox(
          width: w,
          height: rows * u,
          child: Stack(
            children: <Widget>[
              PixelScene(
                spec: spec,
                mood: m,
                top: _tileTop,
                bottom: _tileBottom,
              ),
              Positioned(
                left: 11 * u,
                top: (8.5 - _tileTop) * u,
                right: full ? 64 * u : 11 * u,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      place,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: base.copyWith(
                        fontSize: full ? 6.9 * u : 10 * u,
                        fontWeight: FontWeight.w500,
                        color: m.text,
                        height: 1.15,
                      ),
                    ),
                    Text(
                      condition,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: base.copyWith(
                        fontSize: full ? 4.9 * u : 7.5 * u,
                        fontWeight: FontWeight.w500,
                        color: Color.lerp(m.text, m.sky[3], 0.12),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                right: 9.5 * u,
                top: full ? (8 - _tileTop) * u : null,
                bottom: full ? null : 44 * u,
                child: PixelTemperature(
                  value: temperatureLabel(weather.temp),
                  pixel: fp,
                  color: m.text,
                  shadow: m.shadow,
                  textKey: ValueKey<String>('weather-temp-${weather.id}'),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final List<WeatherDay> days = full ? weather.daily : const <WeatherDay>[];
    return ClipRRect(
      borderRadius: BorderRadius.circular(kDashboardCardRadius),
      child: ColoredBox(
        color: m.ground,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
          children: <Widget>[
            scene,
            if (days.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
                child: PixelDailyList(
                  dense: true,
                  mood: m,
                  days: <PixelDayRow>[
                    for (int i = 0; i < days.length; i++)
                      PixelDayRow(
                        label: days[i].date == null
                            ? ''
                            : _day(days[i].date!, locale),
                        code: days[i].code,
                        min: days[i].min,
                        max: days[i].max,
                      ),
                  ],
                ),
              ),
            if (fill) const Spacer(),
            if (footer.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                child: Text(
                  footer,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: Color.lerp(m.text, m.ground, 0.4),
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.1,
                  ),
                ),
              )
            else
              const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

String _day(DateTime d, String locale) {
  try {
    return DateFormat.E(locale).format(d.toLocal());
  } on Object {
    return DateFormat.E('en').format(d.toLocal());
  }
}
