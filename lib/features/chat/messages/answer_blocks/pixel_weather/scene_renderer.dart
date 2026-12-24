// The still part of the pixel landscape, drawn pixel by pixel into a small
// buffer (160 x 165) and turned into a ui.Image once per look.
//
// The buffer holds palette slots, not colours: steps of the sky ramp
// (0..5), steps of the land ramp (8..13) and a few named slots. Ordered
// (Bayer 4x4) dithering picks between two neighbouring steps, which is what
// gives the reference its dotted gradients. The lake mirrors the slots above
// the horizon one step darker, so every look reflects itself.

import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_mood.dart';

/// The pixel grid of the whole card (scene and ground under the chart).
const int kSceneW = 160;
const int kSceneH = 165;

/// The lake's edge.
const int kHorizon = 82;

/// Where the solid ground under the reeds begins.
const int kGroundTop = 123;

/// Named palette slots.
const int kSun = 16;
const int kWindow = 17;
const int kCrater = 18;
const int kGlint = 19;
const int kWall = 20;
const int kGround = 21;
const int kStar = 22;
const int kSnow = 23;

const List<int> _bayer4 = <int>[
  0, 8, 2, 10, //
  12, 4, 14, 6,
  3, 11, 1, 9,
  15, 7, 13, 5,
];

/// The Bayer threshold of a pixel, in (0, 1).
double bayer(int x, int y) => (_bayer4[(y & 3) * 4 + (x & 3)] + 0.5) / 16;

/// A stable hash of a lattice point, in [0, 1).
double hash2(int x, int y, int seed) {
  int h = x * 374761393 + y * 668265263 + seed * 1274126177;
  h = (h ^ (h >> 13)) * 1103515245;
  h = h ^ (h >> 16);
  return (h & 0x7fffffff) / 0x80000000;
}

/// Smooth 1-D value noise in [0, 1).
double noise1(double x, int seed) {
  final int i = x.floor();
  final double f = x - i;
  final double u = f * f * (3 - 2 * f);
  final double a = hash2(i, 0, seed);
  final double b = hash2(i + 1, 0, seed);
  return a + (b - a) * u;
}

/// Smooth 2-D value noise in [0, 1).
double noise2(double x, double y, int seed) {
  final int ix = x.floor();
  final int iy = y.floor();
  final double fx = x - ix;
  final double fy = y - iy;
  final double ux = fx * fx * (3 - 2 * fx);
  final double uy = fy * fy * (3 - 2 * fy);
  final double a = hash2(ix, iy, seed);
  final double b = hash2(ix + 1, iy, seed);
  final double c = hash2(ix, iy + 1, seed);
  final double d = hash2(ix + 1, iy + 1, seed);
  return a + (b - a) * ux + (c - a) * uy + (a - b - c + d) * ux * uy;
}

/// What one scene shows.
class SceneSpec {
  const SceneSpec({
    required this.phase,
    required this.kind,
    required this.arc,
    this.seed = 7,
    this.compact = false,
  });

  final DayPhase phase;
  final WeatherKind kind;

  /// The sun's (or moon's) way along its arc, 0..1 (see [skyArc]).
  final double arc;
  final int seed;

  /// A small tile: larger text left and larger digits right, so the disc
  /// stays between the two and the right cloud goes.
  final bool compact;

  bool get night => phase == DayPhase.night || phase == DayPhase.dusk;

  /// The disc in the sky: the sun by day, the moon at night.
  ///
  /// Its path keeps clear of the place name (rows 8..24 on the left) and of
  /// the big digits (rows 8..46 from column 93).
  ({double x, double y, double r}) get disc {
    if (phase == DayPhase.dusk) return (x: 112, y: 76, r: 10);
    final bool low = phase == DayPhase.dawn || phase == DayPhase.sunset;
    if (compact && !low) return (x: 76, y: 24, r: 8);
    if (phase == DayPhase.night) {
      final double a = arc.clamp(0.0, 1.0);
      return (x: 34 + 50 * a, y: 47 - 13 * math.sin(math.pi * a), r: 8);
    }
    if (phase == DayPhase.dawn) return (x: 19, y: 61, r: 11.5);
    if (phase == DayPhase.sunset) {
      return (x: compact ? 84 : 100, y: compact ? 58 : 61, r: 11.5);
    }
    final double a = arc.clamp(_sunPath.first.$1, _sunPath.last.$1);
    int i = 1;
    while (i < _sunPath.length - 1 && a > _sunPath[i].$1) {
      i++;
    }
    final (double a0, double x0, double y0) = _sunPath[i - 1];
    final (double a1, double x1, double y1) = _sunPath[i];
    final double t = (a - a0) / (a1 - a0);
    return (x: x0 + (x1 - x0) * t, y: y0 + (y1 - y0) * t, r: 9.5);
  }

  /// Whether the disc shows (clear or broken cloud, or a pale fog sun).
  bool get discShows =>
      phase != DayPhase.dusk &&
      (kind.showsSky || (kind == WeatherKind.fog && !night));

  String get key =>
      '${phase.name}|${kind.name}|${(arc * 48).round()}|$seed|$compact';
}

/// The sun's way over the day: (arc, x, y).
const List<(double, double, double)> _sunPath = <(double, double, double)>[
  (0.05, 32, 47),
  (0.11, 38, 42),
  (0.19, 47, 35),
  (0.27, 60, 27),
  (0.40, 66, 25),
  (0.60, 71, 28),
  (0.76, 80, 43),
  (0.93, 98, 58),
];

class _Buf {
  _Buf() : px = Uint8List(kSceneW * kSceneH);

  final Uint8List px;

  int get(int x, int y) =>
      px[y.clamp(0, kSceneH - 1) * kSceneW + x.clamp(0, kSceneW - 1)];

  void set(int x, int y, int v) {
    if (x < 0 || y < 0 || x >= kSceneW || y >= kSceneH) return;
    px[y * kSceneW + x] = v;
  }
}

/// A sky step for tone [t] (0..5), dithered at (x, y).
int skyAt(double t, int x, int y) {
  final double c = t.clamp(0.0, 5.0);
  final int i = c.floor();
  if (i >= 5) return 5;
  return bayer(x, y) < c - i ? i + 1 : i;
}

/// A land step for tone [t] (0..5), dithered at (x, y).
int landAt(double t, int x, int y) => 8 + skyAt(t, x, y);

double _smooth(double e0, double e1, double v) {
  final double t = ((v - e0) / (e1 - e0)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// Paints the still scene into palette slots.
Uint8List renderSceneSlots(SceneSpec s) {
  final _Buf b = _Buf();
  final _Look look = _Look(s);
  _sky(b, s, look);
  if (look.stars > 0) _stars(b, s, look);
  if (s.discShows) _disc(b, s);
  _farRidge(b, s, look);
  _mountain(b, s, look);
  _clouds(b, s, look);
  _hills(b, s, look);
  _forest(b, s, look);
  _house(b, s, look);
  _haze(b, s, look);
  _lake(b, s, look);
  _boat(b);
  _foreground(b, s, look);
  return b.px;
}

/// Tones per look.
class _Look {
  _Look(SceneSpec s)
    : skyTop = switch (s.phase) {
        DayPhase.night => 0.9,
        DayPhase.dusk => 1.2,
        DayPhase.dawn => 2.4,
        DayPhase.sunset => 1.9,
        DayPhase.golden => 2.1,
        _ => 1.9,
      },
      skyLow = switch (s.phase) {
        DayPhase.night => 2.0,
        DayPhase.dusk => 4.1,
        DayPhase.dawn => 4.2,
        DayPhase.sunset => 3.9,
        DayPhase.golden => 3.9,
        _ => 3.7,
      },
      halo = s.discShows ? (s.night ? 1.1 : 1.6) : 0,
      stars = switch ((s.phase, s.kind.showsSky)) {
        (DayPhase.night, true) => 1.0,
        (DayPhase.dusk, true) => 0.35,
        _ => 0.0,
      },
      haze = switch (s.kind) {
        WeatherKind.fog => 0.78,
        WeatherKind.heavyRain || WeatherKind.thunder => 0.5,
        WeatherKind.rain || WeatherKind.drizzle => 0.42,
        WeatherKind.snow => 0.45,
        WeatherKind.overcast => 0.22,
        _ => s.phase == DayPhase.dawn ? 0.3 : 0.08,
      },
      sunLeft = s.disc.x < 60;

  final double skyTop;
  final double skyLow;
  final double halo;
  final double stars;
  final double haze;
  final bool sunLeft;

  bool get dark => skyTop < 1.5;
}

double _skyTone(SceneSpec s, _Look l, int x, int y) {
  final double t = math.pow(y / kHorizon, 0.85).toDouble();
  double tone = l.skyTop + (l.skyLow - l.skyTop) * t;
  if (l.halo > 0) {
    final d = s.disc;
    final double dist = math.sqrt(
      (x - d.x) * (x - d.x) + (y - d.y) * (y - d.y) * 1.3,
    );
    final double k = (1 - dist / (s.night ? 30 : 38)).clamp(0.0, 1.0);
    tone += l.halo * k * k;
  }
  if (!s.kind.showsSky) {
    // A lid of cloud: flatter, darker at the top, mottled.
    tone = tone * 0.75 + 0.6;
    if (s.kind != WeatherKind.fog) {
      tone += 1.3 * (noise2(x * 0.06 + y * 0.03, y * 0.16, s.seed + 50) - 0.5);
    }
  }
  return tone;
}

void _sky(_Buf b, SceneSpec s, _Look l) {
  for (int y = 0; y < kHorizon; y++) {
    for (int x = 0; x < kSceneW; x++) {
      b.set(x, y, skyAt(_skyTone(s, l, x, y), x, y));
    }
  }
}

void _stars(_Buf b, SceneSpec s, _Look l) {
  final double cut = 1 - 0.012 * l.stars;
  for (int y = 0; y < 70; y++) {
    for (int x = 0; x < kSceneW; x++) {
      if (hash2(x, y, s.seed + 5) > cut) b.set(x, y, kStar);
    }
  }
  // A few bright crosses.
  for (int i = 0; i < (5 * l.stars).round(); i++) {
    final int x = 8 + (hash2(i, 1, s.seed + 9) * 140).round();
    final int y = 4 + (hash2(i, 2, s.seed + 9) * 50).round();
    for (final (int, int) o in const <(int, int)>[
      (0, 0),
      (1, 0),
      (-1, 0),
      (0, 1),
      (0, -1),
    ]) {
      b.set(x + o.$1, y + o.$2, kStar);
    }
  }
}

void _disc(_Buf b, SceneSpec s) {
  final d = s.disc;
  final double r = d.r;
  final bool fog = s.kind == WeatherKind.fog;
  for (int y = (d.y - r - 1).floor(); y <= (d.y + r + 1).ceil(); y++) {
    for (int x = (d.x - r - 1).floor(); x <= (d.x + r + 1).ceil(); x++) {
      final double dx = x + 0.5 - d.x;
      final double dy = y + 0.5 - d.y;
      if (dx * dx + dy * dy > r * r) continue;
      if (y >= kHorizon) continue;
      if (fog && bayer(x, y) > 0.55) continue;
      b.set(x, y, kSun);
    }
  }
  if (s.phase == DayPhase.night) {
    // Craters.
    const List<(double, double, double)> craters = <(double, double, double)>[
      (-2.6, -1.2, 2.3),
      (2.2, 2.0, 1.9),
      (2.8, -3.0, 1.2),
      (-1.0, 4.0, 1.1),
      (-3.8, 2.4, 0.9),
    ];
    for (final (double cx, double cy, double cr) in craters) {
      for (int y = (d.y + cy - cr).floor(); y <= (d.y + cy + cr).ceil(); y++) {
        for (
          int x = (d.x + cx - cr).floor();
          x <= (d.x + cx + cr).ceil();
          x++
        ) {
          final double dx = x + 0.5 - d.x - cx;
          final double dy = y + 0.5 - d.y - cy;
          if (dx * dx + dy * dy <= cr * cr && b.get(x, y) == kSun) {
            b.set(x, y, kCrater);
          }
        }
      }
    }
  }
}

/// Mixes slot [v] into (x, y) where the dither threshold is below [f].
void _over(_Buf b, int x, int y, double f, int v) {
  if (bayer(x, y) < f) b.set(x, y, v);
}

void _farRidge(_Buf b, SceneSpec s, _Look l) {
  for (int x = 0; x < kSceneW; x++) {
    final double right = _smooth(100, 150, x.toDouble());
    final double top =
        64 -
        9 * right +
        7 * noise1(x * 0.045 + 3, s.seed) +
        1.5 * noise1(x * 0.3, s.seed + 1);
    for (int y = top.floor(); y < kHorizon; y++) {
      final double tone =
          _skyTone(s, l, x, y) - 0.9 + 0.5 * noise2(x * 0.4, y * 0.2, 3);
      b.set(x, y, skyAt(tone, x, y));
    }
  }
}

double _cone(int x) {
  final double a = 35 + (x < 52 ? (52 - x) * 1.05 : (x - 52) * 1.05);
  final double c = 45 + (x - 67).abs() * 1.0;
  final double d = 59 + (x - 34).abs() * 0.8;
  return math.min(a, math.min(c, d));
}

double _peak(int x, int seed) {
  double top = _cone(x);
  top += 2.6 * (noise1(x * 0.35, seed + 21) - 0.5);
  top += 1.2 * (hash2(x, 3, seed) - 0.5);
  return top;
}

void _mountain(_Buf b, SceneSpec s, _Look l) {
  final bool snowy = s.kind == WeatherKind.snow;
  // Warm light paints the rock in the land colours; the rest of the day
  // (and the moon) keep it in the pale sky colours, like distant rock.
  final bool warm =
      s.phase == DayPhase.dawn ||
      s.phase == DayPhase.golden ||
      s.phase == DayPhase.sunset ||
      s.phase == DayPhase.dusk;
  final int Function(double, int, int) rock = warm ? landAt : skyAt;
  // Under a lid of cloud the rock goes flat and dim.
  final bool dull = !s.kind.showsSky && s.kind != WeatherKind.fog;
  final double litTone = (warm ? 3.1 : 4.0) - (dull ? 0.8 : 0);
  final double shadeTone = (warm ? 2.0 : 2.9) - (dull ? 0.3 : 0);
  for (int x = 0; x < 112; x++) {
    final double top = _peak(x, s.seed);
    // Faces from the smooth outline, so noise does not flip them.
    final bool facesLeft = _cone(x + 1) < _cone(x - 1);
    final bool lit = facesLeft == l.sunLeft;
    final double snowLine =
        top +
        (snowy ? 20 : 9) +
        5 * noise1(x * 0.4 + 9, s.seed) +
        (x - 52).abs() * 0.04;
    for (int y = math.max(0, top.floor()); y < kHorizon; y++) {
      double tone = lit ? litTone : shadeTone;
      tone += 0.45 * (noise2(x * 0.5, y * 0.12, s.seed + 4) - 0.5);
      // Gullies: a few dark streaks on the shaded face.
      if (!lit && noise2(x * 1.1, y * 0.07, 77) > 0.78) tone -= 0.6;
      // The edge against the sky catches the light.
      if (y - top < 1.2 && lit && !dull) tone += 0.6;
      int v;
      if (y < snowLine && top < 60) {
        final double snow = (lit ? 5.0 : 4.2) - (dull ? 1.0 : 0);
        v = skyAt(snow - 0.5 * hash2(x ~/ 2, y, 5), x, y);
        if (!lit && noise2(x * 0.9, y * 0.3, 78) > 0.7) {
          v = rock(shadeTone, x, y);
        }
      } else {
        v = rock(tone, x, y);
      }
      // Haze towards the foot.
      final double h = _smooth(56, kHorizon.toDouble(), y.toDouble()) * 0.6;
      if (h > 0 && bayer(x, y) < h) {
        v = skyAt(_skyTone(s, l, x, y) - 0.2, x, y);
      }
      b.set(x, y, v);
    }
  }
}

class _Cloud {
  const _Cloud(this.x, this.base, this.w, this.h);

  final double x;
  final double base;
  final double w;
  final double h;
}

/// The clouds of a scene. All of them stay below row 47: the place name,
/// the condition line and the big digits sit above it and need a calm sky.
List<_Cloud> _cloudSet(SceneSpec s) {
  final bool showRight = !s.compact;
  // The low sun of the morning stands where the left cloud would be.
  final bool showLeft = s.phase != DayPhase.dawn;
  // Nor may a cloud cover the low sun of the evening (around column 100).
  final bool lowSun = s.phase == DayPhase.golden || s.phase == DayPhase.sunset;
  final List<_Cloud> clear = <_Cloud>[
    if (showLeft) const _Cloud(14, 56, 38, 8),
    if (showRight)
      lowSun ? const _Cloud(142, 54, 44, 7) : const _Cloud(128, 57, 70, 9),
  ];
  return switch (s.kind) {
    WeatherKind.clear => s.phase == DayPhase.night ? const <_Cloud>[] : clear,
    WeatherKind.partlyCloudy => <_Cloud>[
      ...clear,
      if (!lowSun) const _Cloud(82, 58, 34, 8),
      if (!lowSun && showRight) const _Cloud(108, 62, 30, 7),
    ],
    WeatherKind.fog => const <_Cloud>[],
    _ => <_Cloud>[
      const _Cloud(8, 57, 54, 9),
      const _Cloud(44, 61, 40, 8),
      const _Cloud(88, 58, 46, 9),
      if (showRight) const _Cloud(130, 57, 70, 9),
    ],
  };
}

void _clouds(_Buf b, SceneSpec s, _Look l) {
  final List<_Cloud> clouds = _cloudSet(s);
  final bool heavy = !s.kind.showsSky && s.kind != WeatherKind.fog;
  final double light = switch (s.kind) {
    WeatherKind.rain ||
    WeatherKind.heavyRain ||
    WeatherKind.thunder ||
    WeatherKind.drizzle => 3.0,
    WeatherKind.overcast || WeatherKind.snow => 4.2,
    WeatherKind.fog => 4.6,
    _ => s.night ? 3.0 : 5.0,
  };
  final double shade = light - (heavy ? 0.7 : 1.5);
  int ci = 0;
  for (final _Cloud c in clouds) {
    ci++;
    // Puffs along the cloud.
    final int n = math.max(2, (c.w / 7).round());
    final List<(double, double)> puffs = <(double, double)>[
      for (int i = 0; i < n; i++)
        (
          c.x -
              c.w / 2 +
              c.w * (i + 0.5) / n +
              (hash2(i, ci, s.seed + 31) - 0.5) * 4,
          c.h *
              (0.45 +
                  0.55 *
                      math.sin(math.pi * (i + 0.5) / n) *
                      (0.7 + 0.5 * hash2(i, ci, s.seed + 37))),
        ),
    ];
    for (final (double px, double r) in puffs) {
      for (int y = (c.base - r - 1).floor(); y <= c.base.ceil(); y++) {
        for (int x = (px - r - 1).floor(); x <= (px + r + 1).ceil(); x++) {
          final double dx = x + 0.5 - px;
          final double dy = (y + 0.5 - c.base) * 1.15;
          if (dx * dx + dy * dy > r * r || y >= kHorizon) continue;
          final double up = ((c.base - y) / (c.h * 0.9)).clamp(0.0, 1.0);
          double tone = shade + (light - shade) * math.min(1, up * 1.7);
          if (y >= c.base - 1 && !heavy) tone = shade - 0.3;
          b.set(x, y, skyAt(tone, x, y));
        }
      }
    }
  }
}

void _hills(_Buf b, SceneSpec s, _Look l) {
  final bool snowy = s.kind == WeatherKind.snow;
  for (int x = 0; x < 112; x++) {
    final double top =
        kHorizon -
        7 -
        3 * noise1(x * 0.07, s.seed + 41) +
        _smooth(60, 110, x.toDouble()) * 3;
    for (int y = top.floor(); y < kHorizon; y++) {
      final double tone =
          (snowy ? 3.6 : 1.8) +
          0.6 * noise2(x * 0.5, y * 0.5, 12) -
          (y - top) * 0.04;
      int v = landAt(tone, x, y);
      final double h = l.haze * 0.7;
      if (bayer(x, y) < h) v = skyAt(_skyTone(s, l, x, y) - 0.6, x, y);
      b.set(x, y, v);
    }
  }
  // Small pines along the far shore on the left.
  double x = 2;
  int i = 0;
  while (x < 98) {
    final double h = 3 + hash2(i, 4, s.seed) * 6;
    _pine(
      b,
      s,
      x.round(),
      (kHorizon - 6 - h).round(),
      kHorizon,
      0.55,
      far: true,
    );
    x += 3 + hash2(i, 5, s.seed) * 7;
    i++;
  }
}

/// One pine: stacked tiers, 1 px trunk.
void _pine(
  _Buf b,
  SceneSpec s,
  int cx,
  int top,
  int bottom,
  double scale, {
  bool far = false,
}) {
  final bool snowy = s.kind == WeatherKind.snow;
  final bool sunLeft = s.disc.x < cx;
  for (int y = top; y < bottom; y++) {
    final int t = y - top;
    final int tier = t % 5;
    final double half = (t * 0.26 + tier * 0.45) * scale;
    for (int x = (cx - half).floor(); x <= (cx + half).ceil(); x++) {
      if ((x - cx).abs() > half + 0.2) continue;
      final bool edge = sunLeft ? x < cx - half + 1.4 : x > cx + half - 1.4;
      double tone = far ? 1.6 : 1.0;
      if (edge) tone += far ? 0.6 : 0.9;
      int v = landAt(tone, x, y);
      if (snowy && tier <= 1 && (edge || hash2(x, y, 8) > 0.6)) v = kSnow;
      if (far && bayer(x, y) < 0.25) continue;
      b.set(x, y, v);
    }
  }
}

void _forest(_Buf b, SceneSpec s, _Look l) {
  // The dark mass behind the big pines.
  for (int x = 98; x < kSceneW; x++) {
    final double top =
        64 -
        _smooth(100, 150, x.toDouble()) * 6 +
        4 * noise1(x * 0.3, s.seed + 61);
    for (int y = top.floor(); y < kHorizon; y++) {
      b.set(x, y, landAt(1.4 + 0.5 * noise2(x * 0.6, y * 0.6, 62), x, y));
    }
  }
  const List<int> xs = <int>[117, 122, 128, 133, 138, 144, 149, 155, 160];
  for (int i = 0; i < xs.length; i++) {
    final int top = 45 + (hash2(i, 7, s.seed) * 12).round() - (i > 3 ? 3 : 0);
    _pine(b, s, xs[i], top, kHorizon, 1.0);
  }
  _pine(b, s, 99, 63, kHorizon, 0.75);
  _pine(b, s, 102, 60, kHorizon, 0.8);
}

void _house(_Buf b, SceneSpec s, _Look l) {
  final bool lit =
      s.night ||
      s.phase == DayPhase.sunset ||
      ((s.kind.isWet || s.kind == WeatherKind.overcast) &&
          (s.phase == DayPhase.dawn || s.phase == DayPhase.golden));
  final int window = lit ? kWindow : 9;
  const int roof = 9;
  // Wing (right, lower).
  for (int y = 71; y <= 74; y++) {
    for (int x = 113 + (74 - y) ~/ 2; x <= 128 - (74 - y) ~/ 3; x++) {
      b.set(x, y, y == 74 ? 8 : roof);
    }
  }
  for (int y = 75; y <= 81; y++) {
    for (int x = 114; x <= 127; x++) {
      b.set(x, y, kWall);
    }
  }
  // Chimney.
  for (int y = 67; y <= 71; y++) {
    b.set(123, y, roof);
    b.set(124, y, roof);
  }
  // Gable block (left, taller).
  const double apex = 108.5;
  for (int y = 64; y <= 72; y++) {
    final double half = (y - 64) * 0.95 + 0.6;
    for (int x = (apex - half).floor(); x <= (apex + half).ceil(); x++) {
      if ((x + 0.5 - apex).abs() > half) continue;
      final bool inner = (x + 0.5 - apex).abs() < half - 1.6 && y > 66;
      b.set(x, y, inner ? kWall : roof);
    }
  }
  for (int y = 73; y <= 81; y++) {
    for (int x = 104; x <= 113; x++) {
      b.set(x, y, kWall);
    }
  }
  void win(int x, int y, {int w = 2, int h = 2}) {
    for (int dy = 0; dy < h; dy++) {
      for (int dx = 0; dx < w; dx++) {
        b.set(x + dx, y + dy, window);
      }
    }
  }

  win(108, 68, w: 1);
  win(106, 75);
  win(110, 75);
  win(116, 77);
  win(120, 77);
  win(124, 77);
  // Door.
  for (int y = 77; y <= 81; y++) {
    b.set(112, y, roof);
  }
  // Base line and the dock to the left.
  for (int x = 103; x <= 128; x++) {
    b.set(x, 82, 8);
  }
  for (int x = 84; x <= 104; x++) {
    b.set(x, 83, 9);
    if (x % 5 == 0) b.set(x, 84, 9);
  }
}

void _haze(_Buf b, SceneSpec s, _Look l) {
  final bool fog = s.kind == WeatherKind.fog;
  final bool mist = s.phase == DayPhase.dawn || fog;
  if (!mist && l.haze < 0.2) return;
  for (int y = 20; y < kHorizon + 18 && y < kGroundTop; y++) {
    // Bands of mist lying on the valley.
    double f = 0;
    if (fog) {
      f =
          0.35 +
          0.4 * _smooth(30, 70, y.toDouble()) +
          0.18 * math.sin(y * 0.45);
    } else if (mist) {
      f =
          0.42 * math.exp(-math.pow((y - 74) / 7, 2)) +
          0.25 * math.exp(-math.pow((y - 60) / 4, 2));
    } else if (y < kHorizon) {
      f = l.haze * 0.35 * _smooth(30, 80, y.toDouble());
    }
    if (f <= 0.02) continue;
    for (int x = 0; x < kSceneW; x++) {
      final double n = f * (0.75 + 0.5 * noise2(x * 0.06, y * 0.5, 90));
      final int cur = b.get(x, y);
      if (cur == kWindow || cur == kSun) continue;
      final double tone =
          (y < kHorizon
              ? _skyTone(s, l, x, math.min(y, kHorizon - 1))
              : l.skyLow) -
          0.2;
      _over(b, x, y, n, skyAt(tone, x, y));
    }
  }
}

int _darker(int v, int steps) {
  if (v < 8) return math.max(0, v - steps);
  if (v < 16) return math.max(8, v - steps);
  return switch (v) {
    kSun => 4,
    kWall => 12,
    kStar => 3,
    kSnow => 12,
    kCrater => 2,
    _ => v,
  };
}

void _lake(_Buf b, SceneSpec s, _Look l) {
  final bool wet = s.kind.isWet;
  for (int y = kHorizon; y < kGroundTop; y++) {
    final int d = y - kHorizon;
    final double amp = 0.3 + d * (wet ? 0.06 : 0.035);
    final int shift = (math.sin(y * 1.3 + s.seed) * amp).round();
    final int srcY = kHorizon - 1 - d;
    final double fade = _smooth(18, 46, d.toDouble()) * 0.6;
    for (int x = 0; x < kSceneW; x++) {
      int v = b.get(x + shift, math.max(0, srcY));
      if (v == kWindow && !s.night) v = 9;
      v = _darker(v, 1);
      // Far from the shore the water shows its own colour.
      if (bayer(x, y) < fade) v = skyAt(l.skyTop + 0.9, x, y);
      // Long light streaks on the water.
      if (d > 2 && hash2((x + y * 5) ~/ 7, y, s.seed + 70) > 0.9) {
        v = skyAt(l.skyLow - 0.5, x, y);
      }
      b.set(x, y, v);
    }
  }
  // The shore line.
  for (int x = 0; x < kSceneW; x++) {
    b.set(x, kHorizon, 9);
  }
  // Glitter under the disc: rows of short dashes, wider towards us.
  if (s.discShows && s.kind != WeatherKind.fog) {
    final dd = s.disc;
    for (int y = kHorizon + 2; y < kGroundTop; y++) {
      final int d = y - kHorizon;
      final double half = 2 + d * 0.34;
      final int phase = (hash2(y, 1, s.seed + 81) * 6).floor();
      for (int x = (dd.x - half).floor(); x <= (dd.x + half).ceil(); x++) {
        final double edge = 1 - ((x + 0.5 - dd.x).abs() / half);
        if (edge <= 0) continue;
        if ((x + phase) % 7 >= 5) continue;
        if (y.isOdd && hash2(x ~/ 3, y, s.seed + 82) > 0.45) continue;
        if (hash2(x ~/ 2, y, s.seed + 80) < 0.3 + edge * 0.7) {
          b.set(x, y, kGlint);
        }
      }
    }
  }
}

void _boat(_Buf b) {
  const int bx = 64;
  const int by = 97;
  for (int x = bx + 1; x <= bx + 10; x++) {
    b.set(x, by, kWall);
  }
  b.set(bx, by - 1, kWall);
  b.set(bx + 11, by - 1, kWall);
  for (int x = bx + 2; x <= bx + 9; x++) {
    b.set(x, by + 1, 9);
  }
}

void _foreground(_Buf b, SceneSpec s, _Look l) {
  final bool snowy = s.kind == WeatherKind.snow;
  for (int x = 0; x < kSceneW; x++) {
    final double base = kGroundTop - 1 + 2 * noise1(x * 0.2, s.seed + 90);
    double h = 2 + 5 * noise1(x * 0.17, s.seed + 91);
    if (x < 52) h += 11 * (1 - x / 52) * noise1(x * 0.25 + 4, s.seed + 92);
    if (x > 128) h += 8 * ((x - 128) / 32) * noise1(x * 0.3, s.seed + 93);
    if (hash2(x, 1, s.seed + 94) > 0.55) {
      h += 2 + hash2(x, 2, s.seed + 94) * (x < 50 ? 9 : 5);
    }
    final int top = (base - h).round();
    for (int y = top; y < kSceneH; y++) {
      b.set(x, y, kGround);
    }
    if (snowy) b.set(x, top, kSnow);
  }
  // Cattails.
  const List<(int, int)> tails = <(int, int)>[
    (5, 92),
    (11, 99),
    (16, 89),
    (23, 96),
    (29, 102),
    (36, 98),
    (145, 106),
    (151, 101),
  ];
  for (final (int x, int top) in tails) {
    for (int y = top; y < kGroundTop; y++) {
      b.set(x, y, kGround);
    }
    for (int y = top + 1; y < top + 6; y++) {
      b.set(x + 1, y, kGround);
      b.set(x, y, kGround);
    }
    b.set(x, top - 1, kGround);
    if (snowy) b.set(x, top, kSnow);
  }
}

/// Resolves palette slots to colours of [m].
List<ui.Color> slotColors(Mood m) {
  final List<ui.Color> lut = List<ui.Color>.filled(24, m.ground);
  for (int i = 0; i < 6; i++) {
    lut[i] = m.sky[i];
    lut[8 + i] = m.land[i];
  }
  lut[kSun] = m.sun;
  lut[kWindow] = m.window;
  lut[kCrater] = m.crater;
  lut[kGlint] = m.sun;
  lut[kWall] = m.wall;
  lut[kGround] = m.ground;
  lut[kStar] = ui.Color.lerp(m.text, m.sky[5], 0.3)!;
  lut[kSnow] = ui.Color.lerp(m.text, m.sky[5], 0.4)!;
  return lut;
}

/// Turns slots into a picture of [kSceneW] x [kSceneH] logical pixels, one
/// path per colour.
ui.Picture slotsToPicture(Uint8List px, List<ui.Color> lut) {
  final Map<int, ui.Path> paths = <int, ui.Path>{};
  for (int y = 0; y < kSceneH; y++) {
    int x = 0;
    while (x < kSceneW) {
      final int v = px[y * kSceneW + x];
      int e = x + 1;
      while (e < kSceneW && px[y * kSceneW + e] == v) {
        e++;
      }
      final int c = lut[v].toARGB32();
      (paths[c] ??= ui.Path()).addRect(
        ui.Rect.fromLTRB(x.toDouble(), y.toDouble(), e.toDouble(), y + 1.0),
      );
      x = e;
    }
  }
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(rec);
  final ui.Paint paint = ui.Paint()..isAntiAlias = false;
  for (final MapEntry<int, ui.Path> e in paths.entries) {
    canvas.drawPath(e.value, paint..color = ui.Color(e.key));
  }
  return rec.endRecording();
}

/// Rendered scenes, by spec and palette.
class SceneCache {
  SceneCache._();

  static final LinkedHashMap<String, ui.Image> _images =
      LinkedHashMap<String, ui.Image>();
  static final LinkedHashMap<String, Uint8List> _slots =
      LinkedHashMap<String, Uint8List>();
  static const int _max = 28;

  /// The slot buffer for [spec] (cached).
  static Uint8List slots(SceneSpec spec) {
    final Uint8List? hit = _slots.remove(spec.key);
    final Uint8List out = hit ?? renderSceneSlots(spec);
    _slots[spec.key] = out;
    while (_slots.length > _max) {
      _slots.remove(_slots.keys.first);
    }
    return out;
  }

  /// The image of [spec] in [mood] (cached).
  static ui.Image image(SceneSpec spec, Mood mood) {
    final String key = '${spec.key}#${mood.key}';
    final ui.Image? hit = _images.remove(key);
    if (hit != null) {
      _images[key] = hit;
      return hit;
    }
    final ui.Picture pic = slotsToPicture(slots(spec), slotColors(mood));
    final ui.Image img = pic.toImageSync(kSceneW, kSceneH);
    pic.dispose();
    _images[key] = img;
    while (_images.length > _max) {
      // Not disposed here: a painter may still hold it for a cross-fade.
      _images.remove(_images.keys.first);
    }
    return img;
  }
}
