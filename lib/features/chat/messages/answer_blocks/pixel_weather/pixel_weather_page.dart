// The full "weather app" page: the scene large with the scrubber, the
// details of now, and the forecast days, all on the scene's ground colour.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/daily_list.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_font.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_icons.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_weather_card.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_data.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_mood.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_strings.dart';
import 'package:chuk_chat/features/home/services/home_weather.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';
import 'package:chuk_chat/shared/layout/floating_app_bar.dart';
import 'package:chuk_chat/shared/theme/constants.dart' show kRadiusLg;

class PixelWeatherPage extends StatefulWidget {
  const PixelWeatherPage({
    super.key,
    required this.data,
    this.initialSlot = 0,
    this.addToHome = kFeatureAgents ? addWeatherToHome : null,
  });

  final PixelWeatherData data;
  final int initialSlot;

  /// Puts the place on Home; false when it is there already. Null hides the
  /// button: only the Agents build has a Home.
  final Future<bool> Function(String location)? addToHome;

  @override
  State<PixelWeatherPage> createState() => _PixelWeatherPageState();
}

class _PixelWeatherPageState extends State<PixelWeatherPage> {
  late int _selected = widget.initialSlot;
  bool _adding = false;

  Future<void> _addToHome() async {
    final Future<bool> Function(String location)? add = widget.addToHome;
    if (add == null) return;
    final AppLocalizations l = weatherStrings(context);
    setState(() => _adding = true);
    try {
      final bool added = await add(widget.data.location);
      if (!mounted) return;
      if (added) {
        AppNotifications.success(context, l.pxwAddedToHome);
      } else {
        AppNotifications.show(context, l.pxwAlreadyOnHome);
      }
    } catch (error, stack) {
      if (!mounted) return;
      showErrorNotice(
        context,
        error,
        stack: stack,
        what: l.pxwAddToHomeFailed,
        onRetry: _addToHome,
      );
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final PixelWeatherData d = widget.data;
    final AppLocalizations l = weatherStrings(context);
    final bool h12 = uses12h(context);
    final SlotLook look = lookForSlot(d, _selected, l, h12: h12);
    final Mood m = look.mood;
    final ThemeData theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(scaffoldBackgroundColor: m.ground),
      child: FloatingPageScaffold(
        appBar: FloatingAppBar(
          scrim: false,
          backgroundColor: m.ground,
          actions: <Widget>[
            if (widget.addToHome != null && d.location.isNotEmpty)
              FloatingHeaderButton(
                key: const ValueKey<String>('pixel-weather-add-home'),
                icon: Icons.home_rounded,
                tooltip: l.pxwAddToHome,
                busy: _adding,
                onPressed: _addToHome,
              ),
          ],
        ),
        body: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          color: m.ground,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: ListView(
              key: const ValueKey<String>('pixel-weather-page'),
              padding: EdgeInsets.only(
                top: floatingHeaderInset(context).top,
                bottom: MediaQuery.paddingOf(context).bottom + 28,
              ),
              children: <Widget>[
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        PixelWeatherPanel(
                          data: d,
                          selected: _selected,
                          onSelect: (int i) => setState(() => _selected = i),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                          child: _Details(data: d, mood: m, l: l, h12: h12),
                        ),
                        if (d.daily.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
                            child: _Forecast(data: d, mood: m, l: l),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({
    required this.data,
    required this.mood,
    required this.l,
    required this.h12,
  });

  final PixelWeatherData data;
  final Mood mood;
  final AppLocalizations l;
  final bool h12;

  String _num(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final PixelWeatherData d = data;
    final List<(PixelBitmap, String, String)> items =
        <(PixelBitmap, String, String)>[
          if (d.feelsLike != null)
            (detailThermo, l.pxwFeelsLike, temperatureLabel(d.feelsLike)),
          if (d.humidity case final num v)
            (detailHumidity, l.pxwHumidity, '${v.round()}%'),
          if (d.windSpeed case final num v)
            (
              detailWind,
              l.pxwWind,
              '${v.round()} ${d.unitWind}'
                  '${d.windDir == null ? '' : ' ${d.windDir}'}',
            ),
          if (d.precipitation case final double v)
            (detailPrecip, l.pxwPrecipitation, '${_num(v)} ${d.unitPrecip}'),
          if (d.hasSunTimes) ...<(PixelBitmap, String, String)>[
            (detailSunrise, l.pxwSunrise, clockLabel(d.sunrise, h12: h12)),
            (detailSunset, l.pxwSunset, clockLabel(d.sunset, h12: h12)),
          ],
        ];
    if (items.isEmpty) return const SizedBox.shrink();
    final TextStyle base =
        (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
          color: mood.text,
        );
    final Color tile = mixColors(mood.ground, mood.text, 0.07);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final int cols = c.maxWidth >= 520 ? 3 : 2;
        const double gap = 8;
        final double w = (c.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: <Widget>[
            for (final (PixelBitmap icon, String label, String value) in items)
              Container(
                width: w,
                padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                decoration: BoxDecoration(
                  color: tile,
                  borderRadius: BorderRadius.circular(kRadiusLg),
                ),
                child: Row(
                  children: <Widget>[
                    PixelIcon(
                      icon,
                      pixel: 2.4,
                      color: mood.text,
                      second: mood.barPast,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: base.copyWith(
                              fontSize: 12,
                              color: Color.lerp(mood.text, mood.ground, 0.35),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: base.copyWith(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Forecast extends StatelessWidget {
  const _Forecast({required this.data, required this.mood, required this.l});

  final PixelWeatherData data;
  final Mood mood;
  final AppLocalizations l;

  @override
  Widget build(BuildContext context) {
    final String locale =
        Localizations.maybeLocaleOf(context)?.toLanguageTag() ?? 'en';
    String label(int i, WeatherDayData day) {
      if (i == 0) return l.pxwToday;
      final DateTime? date = day.date;
      if (date == null) return '+$i';
      try {
        return DateFormat.E(locale).format(date);
      } on Object {
        return DateFormat.E('en').format(date);
      }
    }

    final TextStyle base =
        (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
          color: mood.text,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          l.pxwForecast,
          style: base.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Color.lerp(mood.text, mood.ground, 0.35),
          ),
        ),
        const SizedBox(height: 6),
        PixelDailyList(
          mood: mood,
          days: <PixelDayRow>[
            for (int i = 0; i < data.daily.length; i++)
              PixelDayRow(
                label: label(i, data.daily[i]),
                code: data.daily[i].code ?? 0,
                min: data.daily[i].min,
                max: data.daily[i].max,
                precipProb: data.daily[i].precipProb,
              ),
          ],
        ),
      ],
    );
  }
}
