// The `<weather>` block as the pixel card reads it: tolerant parsing and the
// 24 hourly slots the scrubber walks through.
//
// Every field may be missing or have the wrong type. Nothing here throws.

import 'dart:math' as math;

/// A clock time of day in hours, e.g. 20.05 for 20:03.
typedef DayHours = double;

/// The default sunrise and sunset when the block has none.
const DayHours kDefaultSunrise = 6.5;
const DayHours kDefaultSunset = 18.5;

Map<String, dynamic> asJsonMap(Object? v) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) {
    return <String, dynamic>{
      for (final MapEntry<Object?, Object?> e in v.entries)
        if (e.key case final String key) key: e.value,
    };
  }
  return const <String, dynamic>{};
}

List<Object?> asJsonList(Object? v) => v is List ? v : const <Object?>[];

double? asDouble(Object? v) {
  if (v is num) return v.isFinite ? v.toDouble() : null;
  if (v is String) {
    final double? d = double.tryParse(v.trim());
    return d != null && d.isFinite ? d : null;
  }
  return null;
}

int? asInt(Object? v) {
  if (v is int) return v;
  if (v is num) return v.isFinite ? v.round() : null;
  if (v is String) {
    final String s = v.trim();
    return int.tryParse(s) ?? double.tryParse(s)?.round();
  }
  return null;
}

String? asString(Object? v) {
  if (v is String) {
    final String s = v.trim();
    return s.isEmpty ? null : s;
  }
  if (v is num) return v.toString();
  return null;
}

/// A time stamp of the block: an optional date and a clock time.
class WeatherStamp {
  const WeatherStamp({this.date, required this.hours});

  /// Midnight of the day, when the stamp carried a date.
  final DateTime? date;

  /// The clock time in hours (0 <= hours < 24).
  final DayHours hours;

  int get hour => hours.floor() % 24;
}

final RegExp _clock = RegExp(r'(\d{1,2}):(\d{2})');
final RegExp _day = RegExp(r'(\d{4})-(\d{2})-(\d{2})');

int _group(Match m, int i) => int.parse(m.group(i) ?? '0');

/// Reads "HH:MM", "YYYY-MM-DD HH:MM" or ISO 8601 ("2026-12-23T14:00",
/// with or without seconds and offset). The clock time is taken as written:
/// the block gives local times of the place, so no zone is applied.
WeatherStamp? parseStamp(Object? raw) {
  final String? s = asString(raw);
  if (s == null) return null;
  final Match? c = _clock.firstMatch(s);
  if (c == null) return null;
  final int h = _group(c, 1);
  final int m = _group(c, 2);
  if (h > 24 || m > 59) return null;
  DateTime? date;
  final Match? d = _day.firstMatch(s);
  if (d != null) {
    final int y = _group(d, 1);
    final int mo = _group(d, 2);
    final int da = _group(d, 3);
    if (mo >= 1 && mo <= 12 && da >= 1 && da <= 31) {
      date = DateTime.utc(y, mo, da);
    }
  }
  return WeatherStamp(date: date, hours: (h % 24) + m / 60);
}

/// The clock time in hours, or null ("06:41", ISO).
DayHours? parseClock(Object? raw) => parseStamp(raw)?.hours;

/// One day of the forecast.
class WeatherDayData {
  const WeatherDayData({
    this.date,
    this.code,
    this.max,
    this.min,
    this.precipProb,
    this.condition,
    this.sunrise,
    this.sunset,
  });

  final DateTime? date;
  final int? code;
  final double? max;
  final double? min;
  final double? precipProb;
  final String? condition;
  final DayHours? sunrise;
  final DayHours? sunset;
}

/// One point of the hourly outlook.
class WeatherPoint {
  const WeatherPoint({
    required this.stamp,
    this.code,
    this.temp,
    this.precipProb,
  });

  final WeatherStamp stamp;
  final int? code;
  final double? temp;
  final double? precipProb;
}

/// One hour of the 24-hour strip.
class HourSlot {
  const HourSlot({
    required this.index,
    required this.hour,
    required this.temp,
    required this.code,
    required this.precipProb,
  });

  /// 0 is the hour the card opens on ("now").
  final int index;

  /// The clock hour, 0..23.
  final int hour;

  /// Null when the block has no temperature for the hour.
  final double? temp;

  /// WMO code.
  final int code;

  /// 0..100, or null.
  final double? precipProb;

  bool get isNow => index == 0;
}

/// The whole block, parsed.
class PixelWeatherData {
  const PixelWeatherData({
    required this.location,
    required this.temp,
    required this.feelsLike,
    required this.condition,
    required this.code,
    required this.humidity,
    required this.windSpeed,
    required this.windDir,
    required this.precipitation,
    required this.unitTemp,
    required this.unitWind,
    required this.unitPrecip,
    required this.time,
    required this.sunrise,
    required this.sunset,
    required this.hasSunTimes,
    required this.daily,
    required this.points,
    required this.slots,
  });

  final String location;
  final double? temp;
  final double? feelsLike;

  /// The condition the block gives for now, or null.
  final String? condition;
  final int code;
  final double? humidity;
  final double? windSpeed;
  final String? windDir;
  final double? precipitation;

  /// "C" or "F" (or what the block says, without a degree sign).
  final String unitTemp;
  final String unitWind;
  final String unitPrecip;

  /// Local time at the place, when given.
  final DayHours? time;
  final DayHours sunrise;
  final DayHours sunset;

  /// Whether sunrise and sunset came from the block (not the default).
  final bool hasSunTimes;
  final List<WeatherDayData> daily;
  final List<WeatherPoint> points;

  /// Always 24 slots.
  final List<HourSlot> slots;

  /// Whether the strip has temperatures to draw.
  bool get hasBars => slots.where((HourSlot s) => s.temp != null).length >= 2;

  /// The hour of slot 0 as a fraction (the minutes of `current.time`).
  DayHours hoursOf(int slot) {
    final DayHours? now = time;
    if (slot == 0 && now != null) return now;
    return slots[slot.clamp(0, slots.length - 1)].hour.toDouble();
  }

  static PixelWeatherData parse(Map<String, dynamic> data, {DateTime? now}) {
    final Map<String, dynamic> cur = asJsonMap(data['current']);
    final List<WeatherDayData> daily = <WeatherDayData>[
      for (final Object? raw in asJsonList(data['daily']))
        if (raw is Map) _parseDay(asJsonMap(raw)),
    ];
    final List<WeatherPoint> points = <WeatherPoint>[
      for (final Object? raw in asJsonList(data['hourly']))
        if (raw is Map) ?_parsePoint(asJsonMap(raw)),
    ];
    final DayHours? time = parseClock(cur['time']);
    final WeatherDayData? today = daily.isEmpty ? null : daily.first;
    final DayHours? sunrise = parseClock(cur['sunrise']) ?? today?.sunrise;
    final DayHours? sunset = parseClock(cur['sunset']) ?? today?.sunset;
    final double? temp = asDouble(cur['temp']);
    final int? code = asInt(cur['code']);
    final int startHour =
        time?.floor() ??
        (points.isEmpty ? null : points.first.stamp.hour) ??
        (now ?? DateTime.now()).hour;
    final List<HourSlot> slots = buildSlots(
      startHour: startHour,
      startHours: time,
      points: points,
      daily: daily,
      currentTemp: temp,
      currentCode: code,
    );
    return PixelWeatherData(
      location: asString(data['location']) ?? '',
      temp: temp,
      feelsLike: asDouble(cur['feels_like']),
      condition: asString(cur['condition']),
      code: code ?? (slots.isEmpty ? 0 : slots.first.code),
      humidity: asDouble(cur['humidity']),
      windSpeed: asDouble(cur['wind_speed']),
      windDir: asString(cur['wind_dir']),
      precipitation: asDouble(cur['precipitation']),
      unitTemp: _unit(cur['unit_temp']),
      unitWind: asString(cur['unit_wind']) ?? 'km/h',
      unitPrecip: asString(cur['unit_precip']) ?? 'mm',
      time: time,
      sunrise: sunrise ?? kDefaultSunrise,
      sunset: sunset ?? kDefaultSunset,
      hasSunTimes: sunrise != null && sunset != null,
      daily: List<WeatherDayData>.unmodifiable(daily),
      points: List<WeatherPoint>.unmodifiable(points),
      slots: List<HourSlot>.unmodifiable(slots),
    );
  }
}

String _unit(Object? raw) {
  final String s = (asString(raw) ?? 'C').replaceAll('°', '').trim();
  return s.isEmpty ? 'C' : s;
}

WeatherDayData _parseDay(Map<String, dynamic> d) {
  final WeatherStamp? stamp = parseStamp('${asString(d['date']) ?? ''} 00:00');
  return WeatherDayData(
    date: stamp?.date,
    code: asInt(d['code']),
    max: asDouble(d['temp_max']) ?? asDouble(d['max']),
    min: asDouble(d['temp_min']) ?? asDouble(d['min']),
    precipProb: asDouble(d['precip_prob']),
    condition: asString(d['condition']),
    sunrise: parseClock(d['sunrise']),
    sunset: parseClock(d['sunset']),
  );
}

WeatherPoint? _parsePoint(Map<String, dynamic> p) {
  final WeatherStamp? stamp = parseStamp(p['time']);
  if (stamp == null) return null;
  return WeatherPoint(
    stamp: stamp,
    code: asInt(p['code']),
    temp: asDouble(p['temp']),
    precipProb: asDouble(p['precip_prob']),
  );
}

/// Hours from the start of the strip to each point, in order.
///
/// The first point lands within ±12 h of the start; every later point is
/// placed after the one before it (a time without a date that is earlier
/// than the last one is the next day).
List<double> pointOffsets(DayHours start, List<WeatherPoint> points) {
  final List<double> out = <double>[];
  WeatherPoint? first;
  double firstOffset = 0;
  for (final WeatherPoint p in points) {
    if (first == null) {
      double o = p.stamp.hours - start;
      if (o <= -12) o += 24;
      if (o > 12) o -= 24;
      first = p;
      firstOffset = o;
      out.add(o);
      continue;
    }
    double o;
    final DateTime? d0 = first.stamp.date;
    final DateTime? d1 = p.stamp.date;
    if (d0 != null && d1 != null) {
      final int days = d1.difference(d0).inHours ~/ 24;
      o = firstOffset + days * 24 + (p.stamp.hours - first.stamp.hours);
    } else {
      o = p.stamp.hours - start;
      final double prev = out.last;
      while (o < prev - 0.001) {
        o += 24;
      }
    }
    out.add(o);
  }
  return out;
}

/// The 24 slots from [startHour]: temperatures interpolated between the
/// points, code and precipitation from the nearest point. Slot 0 takes the
/// current temperature and code when the block has them. Without hourly
/// temperatures the bars follow a day curve between the daily min and max.
List<HourSlot> buildSlots({
  required int startHour,
  DayHours? startHours,
  required List<WeatherPoint> points,
  required List<WeatherDayData> daily,
  double? currentTemp,
  int? currentCode,
}) {
  final DayHours start = startHours ?? startHour.toDouble();
  final List<double> offsets = pointOffsets(start, points);
  // Temperature anchors (offset, temp), sorted.
  final List<(double, double)> anchors = <(double, double)>[
    for (int i = 0; i < points.length; i++)
      if (points[i].temp case final double t) (offsets[i], t),
  ];
  if (currentTemp != null) {
    anchors.removeWhere(((double, double) a) => a.$1.abs() < 0.5);
    anchors.add((0, currentTemp));
  }
  anchors.sort(
    ((double, double) a, (double, double) b) => a.$1.compareTo(b.$1),
  );
  final bool hourlyTemps = anchors.length >= 2;

  final List<HourSlot> out = <HourSlot>[];
  for (int i = 0; i < 24; i++) {
    final int hour = (startHour + i) % 24;
    final double at = (startHour + i) - start;
    // Nearest point that has a code / a precipitation value.
    int? code;
    double? precip;
    double best = double.infinity;
    double bestP = double.infinity;
    for (int k = 0; k < points.length; k++) {
      final double d = (offsets[k] - at).abs();
      if (points[k].code != null && d < best) {
        best = d;
        code = points[k].code;
      }
      if (points[k].precipProb != null && d < bestP) {
        bestP = d;
        precip = points[k].precipProb;
      }
    }
    final WeatherDayData? day = _dayFor(daily, start, at);
    final double? low = day?.min;
    final double? high = day?.max;
    double? temp;
    if (hourlyTemps) {
      temp = _interpolate(anchors, at);
    } else if (low != null && high != null) {
      temp = diurnal(low, high, hour.toDouble());
    } else if (i == 0) {
      temp = currentTemp;
    }
    if (i == 0 && currentTemp != null) temp = currentTemp;
    code ??= day?.code;
    precip ??= day?.precipProb;
    if (i == 0 && currentCode != null) code = currentCode;
    out.add(
      HourSlot(
        index: i,
        hour: hour,
        temp: temp,
        code: code ?? currentCode ?? 0,
        precipProb: precip,
      ),
    );
  }
  return out;
}

/// The day of [daily] an offset falls on (today, then tomorrow).
WeatherDayData? _dayFor(List<WeatherDayData> daily, DayHours start, double at) {
  if (daily.isEmpty) return null;
  final int dayIndex = ((start + at) / 24).floor();
  return daily[dayIndex.clamp(0, daily.length - 1)];
}

double _interpolate(List<(double, double)> anchors, double at) {
  if (at <= anchors.first.$1) return anchors.first.$2;
  if (at >= anchors.last.$1) return anchors.last.$2;
  for (int i = 1; i < anchors.length; i++) {
    final (double x1, double y1) = anchors[i];
    if (at <= x1) {
      final (double x0, double y0) = anchors[i - 1];
      final double span = x1 - x0;
      if (span <= 0) return y1;
      return y0 + (y1 - y0) * (at - x0) / span;
    }
  }
  return anchors.last.$2;
}

/// A simple day curve: the low at 03:00, the high at 15:00.
double diurnal(double min, double max, double hour) {
  final double lo = math.min(min, max);
  final double hi = math.max(min, max);
  final double k = (1 - math.cos(2 * math.pi * (hour - 3) / 24)) / 2;
  return lo + (hi - lo) * k;
}
