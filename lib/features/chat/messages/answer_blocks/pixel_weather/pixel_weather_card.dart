// The pixel weather card: the landscape for the selected hour, place and
// condition top left, the big pixel temperature top right, the 24 hour
// scrubber at the bottom. Tapping the scene opens the full page.

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/hour_chart.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_font.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_icons.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_weather_page.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/scene_renderer.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/scene_view.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_data.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_mood.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_strings.dart';
import 'package:chuk_chat/l10n/app_localizations.dart';
import 'package:chuk_chat/shared/theme/constants.dart' show kRadiusXl;

/// The width the panel is laid out at before it is scaled to fit.
const double kPanelDesignWidth = 460;

/// Where the chart starts, in grid rows.
const double kChartTop = 126;

/// Everything one hour of the strip shows.
class SlotLook {
  const SlotLook({
    required this.spec,
    required this.mood,
    required this.condition,
    required this.temp,
    required this.knob,
  });

  final SceneSpec spec;
  final Mood mood;
  final String condition;
  final String temp;
  final PixelBitmap knob;
}

/// The look of slot [i] of [d].
SlotLook lookForSlot(
  PixelWeatherData d,
  int i,
  AppLocalizations l, {
  required bool h12,
}) {
  final int idx = i.clamp(0, d.slots.length - 1);
  final HourSlot slot = d.slots[idx];
  final DayHours hours = d.hoursOf(idx);
  final DayPhase phase = phaseFor(hours, d.sunrise, d.sunset);
  final WeatherKind kind = kindForCode(slot.code);
  final SceneSpec spec = SceneSpec(
    phase: phase,
    kind: kind,
    arc: skyArc(hours, d.sunrise, d.sunset),
  );
  final String? given = d.condition;
  String condition;
  if (idx == 0 && given != null) {
    condition = given;
  } else if (slot.hour == sunsetHour(d.sunset) && phase == DayPhase.sunset) {
    condition = l.pxwSunsetAt(clockLabel(d.sunset, h12: h12));
  } else if (slot.hour == sunriseHour(d.sunrise) && !isDark(phase)) {
    condition = l.pxwSunriseAt(clockLabel(d.sunrise, h12: h12));
  } else {
    final bool cloudingOver =
        kind == WeatherKind.partlyCloudy &&
        <HourSlot>[
          for (int k = idx + 1; k <= idx + 3 && k < d.slots.length; k++)
            d.slots[k],
        ].any((HourSlot s) => kindForCode(s.code).falls);
    condition = conditionName(l, slot.code, phase, cloudingOver: cloudingOver);
  }
  return SlotLook(
    spec: spec,
    mood: moodFor(phase, kind),
    condition: condition,
    temp: temperatureLabel(slot.temp ?? (idx == 0 ? d.temp : null)),
    knob: knobFor(phase, kind),
  );
}

/// The first part of a place name ("Kiel" of "Kiel, Germany").
String shortPlace(String location) {
  final int comma = location.indexOf(',');
  return (comma > 0 ? location.substring(0, comma) : location).trim();
}

/// The card's face, at any width: scene, texts, temperature and the
/// scrubber. Its owner holds the selected slot.
class PixelWeatherPanel extends StatelessWidget {
  const PixelWeatherPanel({
    super.key,
    required this.data,
    required this.selected,
    required this.onSelect,
    this.onOpen,
    this.frame,
    this.animate = true,
  });

  final PixelWeatherData data;
  final int selected;
  final ValueChanged<int> onSelect;

  /// Tap on the scene. Null: the scene is not a target.
  final VoidCallback? onOpen;

  /// Pins the animation frame (previews).
  final int? frame;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l = weatherStrings(context);
    final bool h12 = uses12h(context);
    final SlotLook look = lookForSlot(data, selected, l, h12: h12);
    final bool bars = data.hasBars;
    final int rows = bars ? kSceneH : kChartTop.toInt() + 2;
    // Laid out at one design width and scaled to fit: the face keeps its
    // proportions at any width, and no LayoutBuilder (Home rows measure
    // their tiles' intrinsic height).
    const double w = kPanelDesignWidth;
    const double u = w / kSceneW;
    return AspectRatio(
      aspectRatio: kSceneW / rows,
      child: FittedBox(
        fit: BoxFit.fill,
        child: Builder(
          builder: (BuildContext context) {
            final TextStyle base =
                Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
            final Mood m = look.mood;

            final PixelGlyph glyph = layoutPixelText(look.temp);
            double fp = 1.22 * u;
            if ((glyph.width + 1) * fp > 74 * u) {
              fp = 74 * u / (glyph.width + 1);
            }
            return SizedBox(
              width: w,
              height: rows * u,
              child: Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: PixelScene(
                      spec: look.spec,
                      mood: m,
                      bottom: rows,
                      animate: animate,
                      frame: frame,
                    ),
                  ),
                  if (onOpen != null)
                    Positioned(
                      left: 0,
                      top: 0,
                      right: 0,
                      height: kChartTop * u,
                      child: Semantics(
                        button: true,
                        label: l.pxwOpenDetails,
                        child: GestureDetector(
                          key: const ValueKey<String>('pixel-weather-open'),
                          behavior: HitTestBehavior.opaque,
                          onTap: onOpen,
                        ),
                      ),
                    ),
                  Positioned(
                    left: 11 * u,
                    top: 8.5 * u,
                    right: (glyph.width + 4) * fp + 10 * u,
                    child: IgnorePointer(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            shortPlace(data.location),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: base.copyWith(
                              fontSize: 6.9 * u,
                              fontWeight: FontWeight.w500,
                              color: m.text,
                              height: 1.15,
                              letterSpacing: -0.2,
                            ),
                          ),
                          SizedBox(height: 0.9 * u),
                          Text(
                            look.condition,
                            key: const ValueKey<String>(
                              'pixel-weather-condition',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: base.copyWith(
                              fontSize: 4.9 * u,
                              fontWeight: FontWeight.w500,
                              color: Color.lerp(m.text, m.sky[3], 0.12),
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    right: 9.5 * u,
                    top: 8 * u,
                    child: IgnorePointer(
                      child: PixelTemperature(
                        value: look.temp,
                        pixel: fp,
                        color: m.text,
                        shadow: m.shadow,
                        animate: animate,
                        textKey: const ValueKey<String>('pixel-weather-temp'),
                      ),
                    ),
                  ),
                  if (bars)
                    Positioned(
                      left: 0,
                      top: kChartTop * u,
                      child: HourChart(
                        slots: data.slots,
                        selected: selected,
                        onSelect: onSelect,
                        unit: u,
                        mood: m,
                        knob: look.knob,
                        hourLabel: selected == 0
                            ? l.pxwNow
                            : hourLabel(l, data.slots[selected].hour, h12: h12),
                        axisLabel: (int i) {
                          final int h = data.slots[i].hour;
                          return h % 6 == 0 ? hourLabel(l, h, h12: h12) : null;
                        },
                        textStyle: base.copyWith(fontWeight: FontWeight.w500),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The chat card: square-ish, at most 460 wide, centred in the bubble.
class PixelWeatherCard extends StatefulWidget {
  const PixelWeatherCard({super.key, required this.data});

  final Map<String, dynamic> data;

  @override
  State<PixelWeatherCard> createState() => _PixelWeatherCardState();
}

class _PixelWeatherCardState extends State<PixelWeatherCard> {
  late PixelWeatherData _data = PixelWeatherData.parse(widget.data);
  int _selected = 0;

  @override
  void didUpdateWidget(PixelWeatherCard old) {
    super.didUpdateWidget(old);
    if (!identical(old.data, widget.data)) {
      _data = PixelWeatherData.parse(widget.data);
      _selected = _selected.clamp(0, _data.slots.length - 1);
    }
  }

  void _open() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext _) =>
            PixelWeatherPage(data: _data, initialSlot: _selected),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.15,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(kRadiusXl),
              child: PixelWeatherPanel(
                data: _data,
                selected: _selected,
                onSelect: (int i) => setState(() => _selected = i),
                onOpen: _open,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
