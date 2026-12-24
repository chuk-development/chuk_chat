// What an hour looks like: the day phase (from the sun times), the weather
// category (from the WMO code) and the palette the two give together.

import 'dart:ui' show Color;

import 'package:flutter/painting.dart' show HSLColor;

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_data.dart';

enum DayPhase { night, dawn, morning, midday, afternoon, golden, sunset, dusk }

enum WeatherKind {
  clear,
  partlyCloudy,
  overcast,
  fog,
  drizzle,
  rain,
  heavyRain,
  snow,
  thunder,
}

extension WeatherKindX on WeatherKind {
  bool get isWet =>
      this == WeatherKind.drizzle ||
      this == WeatherKind.rain ||
      this == WeatherKind.heavyRain ||
      this == WeatherKind.thunder;

  bool get falls => isWet || this == WeatherKind.snow;

  /// The sun or the moon shows through.
  bool get showsSky =>
      this == WeatherKind.clear || this == WeatherKind.partlyCloudy;
}

/// The category of a WMO code.
WeatherKind kindForCode(int code) {
  if (code <= 0) return WeatherKind.clear;
  if (code == 1 || code == 2) return WeatherKind.partlyCloudy;
  if (code == 3) return WeatherKind.overcast;
  if (code == 45 || code == 48) return WeatherKind.fog;
  if (code >= 51 && code <= 57) return WeatherKind.drizzle;
  if (code == 65 || code == 67 || code == 82) return WeatherKind.heavyRain;
  if ((code >= 61 && code <= 66) || code == 80 || code == 81) {
    return WeatherKind.rain;
  }
  if ((code >= 71 && code <= 77) || code == 85 || code == 86) {
    return WeatherKind.snow;
  }
  if (code >= 95 && code <= 99) return WeatherKind.thunder;
  if (code >= 40 && code < 50) return WeatherKind.fog;
  if (code >= 50 && code < 70) return WeatherKind.rain;
  if (code >= 70 && code < 80) return WeatherKind.snow;
  if (code >= 80 && code < 95) return WeatherKind.rain;
  return WeatherKind.partlyCloudy;
}

/// The phase of the day at [hours] (clock time, fractional) for the given
/// sunrise and sunset.
///
/// The sunset slot is the hour before the sun goes down (19:00 for a sunset
/// at 20:02), so the strip shows the big low sun the hour you would still
/// see it.
DayPhase phaseFor(DayHours hours, DayHours sunrise, DayHours sunset) {
  double sr = sunrise;
  double ss = sunset;
  if (!(ss > sr + 2)) {
    sr = kDefaultSunrise;
    ss = kDefaultSunset;
  }
  final double h = hours % 24;
  final double noon = (sr + ss) / 2;
  final double sunsetStart = (ss - 0.5).floorToDouble();
  if (h < sr - 1.5) return DayPhase.night;
  if (h < sr + 0.5) return DayPhase.dawn;
  if (h >= ss + 1.5) return DayPhase.night;
  if (h >= ss + 0.5) return DayPhase.dusk;
  if (h >= sunsetStart) return DayPhase.sunset;
  if (h >= ss - 3.5) return DayPhase.golden;
  if (h < noon - 2.5) return DayPhase.morning;
  if (h < noon + 1.5) return DayPhase.midday;
  return DayPhase.afternoon;
}

/// The hour slot that carries "Sunrise 7:41 am".
int sunriseHour(DayHours sunrise) => (sunrise + 0.5).floor() % 24;

/// The hour slot that carries "Sunset 8:02 pm".
int sunsetHour(DayHours sunset) => (sunset - 0.5).floor() % 24;

bool isDark(DayPhase p) => p == DayPhase.night || p == DayPhase.dusk;

/// How far the sun (day) or the moon (night) is along its arc, 0..1.
double skyArc(DayHours hours, DayHours sunrise, DayHours sunset) {
  double sr = sunrise;
  double ss = sunset;
  if (!(ss > sr + 2)) {
    sr = kDefaultSunrise;
    ss = kDefaultSunset;
  }
  final double h = hours % 24;
  if (h >= sr - 1.5 && h < ss + 0.5) {
    return ((h - sr) / (ss - sr)).clamp(-0.05, 1.05);
  }
  final double nightLen = 24 - (ss - sr);
  double into = h - ss;
  if (into < 0) into += 24;
  return (into / nightLen).clamp(0.0, 1.0);
}

/// The colours of one look. Two ramps (dark to light): the sky and what is
/// lit by it, and the land. The scene picks steps of these and dithers
/// between neighbours.
class Mood {
  const Mood({
    required this.phase,
    required this.kind,
    required this.sky,
    required this.land,
    required this.sun,
    required this.window,
    required this.wall,
    required this.ground,
    required this.barPast,
    required this.barFuture,
    required this.text,
    required this.shadow,
    required this.crater,
  });

  final DayPhase phase;
  final WeatherKind kind;

  /// Six steps each, dark to light.
  final List<Color> sky;
  final List<Color> land;
  final Color sun;
  final Color window;
  final Color wall;
  final Color ground;
  final Color barPast;
  final Color barFuture;
  final Color text;

  /// The drop shadow under the big temperature.
  final Color shadow;
  final Color crater;

  /// The secondary text colour (condition line, axis labels).
  Color get textDim => mixColors(text, ground, 0.28);

  /// The axis labels under the bars.
  Color get axis => mixColors(barPast, ground, 0.15);

  String get key => '${phase.name}-${kind.name}';
}

Color _c(int v) => Color(0xFF000000 | v);

List<Color> _ramp(List<int> v) => <Color>[for (final int x in v) _c(x)];

class _Base {
  const _Base(
    this.sky,
    this.land,
    this.sun,
    this.ground,
    this.past,
    this.future,
    this.text,
  );

  final List<int> sky;
  final List<int> land;
  final int sun;
  final int ground;
  final int past;
  final int future;
  final int text;
}

// Sampled from the reference frames (dawn mist, teal morning, blue noon,
// gold bright spells, burnt sunset, navy night) and filled in between.
const Map<DayPhase, _Base> _bases = <DayPhase, _Base>{
  DayPhase.dawn: _Base(
    <int>[0x262E48, 0x7A3A50, 0xA8474F, 0xC85A5C, 0xE08672, 0xF8BE9C],
    <int>[0x232A44, 0x46304A, 0x8A3F4C, 0xB24F55, 0xD5776B, 0xF4B396],
    0xFDE6C4,
    0x262E48,
    0xF0A07E,
    0xC9505A,
    0xFDE8CF,
  ),
  DayPhase.morning: _Base(
    <int>[0x123646, 0x17525A, 0x1B8991, 0x3AA39C, 0x8CC8B8, 0xD8ECD6],
    <int>[0x0E2C38, 0x18434D, 0x1D6A70, 0x2A8C8B, 0x5FB2A6, 0xA4DCCB],
    0xF8F0D2,
    0x18434D,
    0xDCCDA2,
    0x2B8C89,
    0xF8F0D2,
  ),
  DayPhase.midday: _Base(
    <int>[0x0C334C, 0x0F5C82, 0x1675A8, 0x3A8DB0, 0x78C3D2, 0xDDE9DA],
    <int>[0x0B2A3B, 0x0F394B, 0x1A5878, 0x1F73A3, 0x4E9FC2, 0xA6D6DF],
    0xF7F0DC,
    0x0F394B,
    0x76C2D1,
    0x1675A8,
    0xF5F0E0,
  ),
  DayPhase.afternoon: _Base(
    <int>[0x0E3447, 0x115F7E, 0x1B7E9E, 0x3F98AE, 0x86C8CC, 0xE4EAD4],
    <int>[0x0C2C3A, 0x113A48, 0x1B5E72, 0x227A8E, 0x55A3B2, 0xA9D8D6],
    0xF7EFD6,
    0x113A48,
    0x86C8CC,
    0x1B7E9E,
    0xF5EFDC,
  ),
  DayPhase.golden: _Base(
    <int>[0x1A2F36, 0x6A5A3C, 0xBE8237, 0xDDA142, 0xF0C068, 0xFBE2A6],
    <int>[0x16262C, 0x10383A, 0x246F68, 0x3A8670, 0x7A9466, 0xCDB773],
    0xFBE7AE,
    0x1A2F36,
    0xE8A93A,
    0x2B7872,
    0xFBEFD0,
  ),
  DayPhase.sunset: _Base(
    <int>[0x2A1920, 0x6E2420, 0xA8352A, 0xCC6236, 0xEE9444, 0xF8C26C],
    <int>[0x24141A, 0x461B1E, 0x6E2420, 0x983428, 0xC45E34, 0xEEA75E],
    0xFBE19C,
    0x2A1920,
    0xF0922E,
    0xA8322A,
    0xFBE2B0,
  ),
  DayPhase.dusk: _Base(
    <int>[0x121830, 0x262848, 0x433764, 0x6E4670, 0xB0607A, 0xEEA48C],
    <int>[0x0F1428, 0x1B1F3C, 0x2C3054, 0x45456C, 0x6E6386, 0xB894A0],
    0xF8D8B0,
    0x121830,
    0xC0687A,
    0x53507E,
    0xF6E2D0,
  ),
  DayPhase.night: _Base(
    <int>[0x050F1F, 0x0A1730, 0x0F2744, 0x1C3B5D, 0x3A6890, 0x8BA3AA],
    <int>[0x040C19, 0x091528, 0x0F2139, 0x1B3150, 0x2C4E6E, 0x58799A],
    0xF3E2A6,
    0x091528,
    0x5B8FB5,
    0x5B8FB5,
    0xF3E5BE,
  ),
};

// The weather ramps: slate teal for rain (the reference's 3 pm), grey blue
// for overcast, ice for snow.
const List<int> _slate = <int>[
  0x0A1C24,
  0x14262E,
  0x2F4A50,
  0x3F5D62,
  0x6A8786,
  0xAABEB4,
];
const List<int> _grey = <int>[
  0x1C2833,
  0x2C3B48,
  0x4A5C6A,
  0x687B88,
  0x98A8B0,
  0xD2D9D8,
];
const List<int> _ice = <int>[
  0x22324A,
  0x3E5672,
  0x6E88A4,
  0xA2B8CC,
  0xD2DFE8,
  0xF4F8FA,
];

Color _toward(Color base, Color target, double hueSat, double light) {
  final HSLColor a = HSLColor.fromColor(base);
  final HSLColor b = HSLColor.fromColor(target);
  double dh = b.hue - a.hue;
  if (dh > 180) dh -= 360;
  if (dh < -180) dh += 360;
  return HSLColor.fromAHSL(
    1,
    (a.hue + dh * hueSat) % 360,
    (a.saturation + (b.saturation - a.saturation) * hueSat).clamp(0.0, 1.0),
    (a.lightness + (b.lightness - a.lightness) * light).clamp(0.0, 1.0),
  ).toColor();
}

List<Color> _shift(
  List<Color> ramp,
  List<int> target,
  double hs,
  double l,
) => <Color>[
  for (int i = 0; i < ramp.length; i++) _toward(ramp[i], _c(target[i]), hs, l),
];

final Map<String, Mood> _moods = <String, Mood>{};

/// [a] moved towards [b] by [t].
Color mixColors(Color a, Color b, double t) => Color.lerp(a, b, t) ?? a;

_Base _baseOf(DayPhase phase) {
  final _Base? base = _bases[phase];
  if (base == null) throw StateError('No palette for ${phase.name}');
  return base;
}

/// The palette for a phase and a weather category. Cached.
Mood moodFor(DayPhase phase, WeatherKind kind) {
  final String key = '${phase.name}-${kind.name}';
  return _moods.putIfAbsent(key, () => _buildMood(phase, kind));
}

Mood _buildMood(DayPhase phase, WeatherKind kind) {
  final _Base b = _baseOf(phase);
  List<Color> sky = _ramp(b.sky);
  List<Color> land = _ramp(b.land);
  Color past = _c(b.past);
  Color future = _c(b.future);
  Color sun = _c(b.sun);
  Color text = _c(b.text);
  Color ground = _c(b.ground);
  final bool dark = isDark(phase);
  // How much the weather takes over the colour (hue/sat) and the light.
  final (List<int>? target, double hs, double l) = switch (kind) {
    WeatherKind.clear || WeatherKind.partlyCloudy => (null, 0.0, 0.0),
    WeatherKind.overcast => (_grey, 0.55, dark ? 0.15 : 0.35),
    WeatherKind.fog => (_grey, 0.45, dark ? 0.25 : 0.45),
    WeatherKind.drizzle => (_slate, 0.7, dark ? 0.2 : 0.55),
    WeatherKind.rain ||
    WeatherKind.heavyRain => (_slate, 0.85, dark ? 0.25 : 0.75),
    WeatherKind.thunder => (_slate, 0.8, dark ? 0.15 : 0.55),
    WeatherKind.snow => (_ice, 0.7, dark ? 0.3 : 0.6),
  };
  if (target != null) {
    sky = _shift(sky, target, hs, l);
    land = _shift(land, target, hs, l);
    past = _toward(past, _c(target[4]), hs, l);
    future = _toward(future, _c(target[3]), hs, l);
    ground = _toward(ground, _c(target[1]), hs, l * 0.8);
    sun = _toward(sun, _c(target[5]), hs * 0.5, l * 0.4);
    if (kind == WeatherKind.thunder) {
      sky = <Color>[for (final Color c in sky) _darken(c, 0.82)];
      land = <Color>[for (final Color c in land) _darken(c, 0.82)];
      ground = _darken(ground, 0.8);
    }
    text = _toward(text, const Color(0xFFF2EEDF), 0.6, 0.3);
  }
  final Color wall = dark || phase == DayPhase.sunset
      ? land[2]
      : mixColors(text, sky[5], 0.35);
  return Mood(
    phase: phase,
    kind: kind,
    sky: List<Color>.unmodifiable(sky),
    land: List<Color>.unmodifiable(land),
    sun: sun,
    window: const Color(0xFFF7D98C),
    wall: wall,
    ground: ground,
    barPast: past,
    barFuture: future,
    text: text,
    shadow: dark ? land[0] : mixColors(sky[1], ground, 0.4),
    crater: const Color(0xFF6A94BA),
  );
}

Color _darken(Color c, double f) {
  final HSLColor h = HSLColor.fromColor(c);
  return h.withLightness((h.lightness * f).clamp(0.0, 1.0)).toColor();
}
