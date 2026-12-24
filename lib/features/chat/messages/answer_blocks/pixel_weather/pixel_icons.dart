// Small painted pixel icons: the scrubber knob (sun, moon, raindrop,
// snowflake), the weather glyph of a forecast day and the glyphs of the
// detail tiles. Each is a little bitmap: '#' main colour, '+' second colour.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_mood.dart';

/// A bitmap icon.
class PixelBitmap {
  const PixelBitmap(this.rows);

  final List<String> rows;

  int get height => rows.length;
  int get width =>
      rows.fold<int>(0, (int a, String r) => math.max(a, r.length));
}

PixelBitmap _disc(int d) {
  final double r = d / 2;
  return PixelBitmap(<String>[
    for (int y = 0; y < d; y++)
      <String>[
        for (int x = 0; x < d; x++)
          math.pow(x + 0.5 - r, 2) + math.pow(y + 0.5 - r, 2) <= r * r
              ? '#'
              : '.',
      ].join(),
  ]);
}

PixelBitmap _crescent(int d) {
  final double r = d / 2;
  return PixelBitmap(<String>[
    for (int y = 0; y < d; y++)
      <String>[
        for (int x = 0; x < d; x++)
          math.pow(x + 0.5 - r, 2) + math.pow(y + 0.5 - r, 2) <= r * r &&
                  math.pow(x + 0.5 - r - d * 0.3, 2) +
                          math.pow(y + 0.5 - r + d * 0.22, 2) >
                      math.pow(r * 0.86, 2)
              ? '#'
              : '.',
      ].join(),
  ]);
}

/// The knob of the scrubber.
final PixelBitmap knobSun = _disc(13);
final PixelBitmap knobMoon = _crescent(13);
const PixelBitmap knobDrop = PixelBitmap(<String>[
  '......#......',
  '.....###.....',
  '.....###.....',
  '....#####....',
  '...#######...',
  '..#########..',
  '.###########.',
  '.###########.',
  '#############',
  '#############',
  '#############',
  '.###########.',
  '..#########..',
  '....#####....',
]);
const PixelBitmap knobFlake = PixelBitmap(<String>[
  '......#......',
  '....#.#.#....',
  '.....###.....',
  '.#....#....#.',
  '..#...#...#..',
  '...#######...',
  '#############',
  '...#######...',
  '..#...#...#..',
  '.#....#....#.',
  '.....###.....',
  '....#.#.#....',
  '......#......',
]);

/// The knob for an hour: drop when it rains, flake when it snows, moon at
/// night, else the sun.
PixelBitmap knobFor(DayPhase phase, WeatherKind kind) {
  if (kind.isWet) return knobDrop;
  if (kind == WeatherKind.snow) return knobFlake;
  if (isDark(phase)) return knobMoon;
  return knobSun;
}

// Day glyphs, 11 x 9.
const PixelBitmap _gSun = PixelBitmap(<String>[
  '.....+.....',
  '.+...+...+.',
  '....###....',
  '...#####...',
  '++.#####.++',
  '...#####...',
  '....###....',
  '.+...+...+.',
  '.....+.....',
]);
const PixelBitmap _gMoon = PixelBitmap(<String>[
  '...####....',
  '..###......',
  '.###.......',
  '.###.......',
  '.###.......',
  '.####...#..',
  '..#######..',
  '...#####...',
  '...........',
]);
const PixelBitmap _gPartly = PixelBitmap(<String>[
  '..+.+......',
  '...###.....',
  '+.#####....',
  '..###++++..',
  '...+######.',
  '..++#######',
  '.+#########',
  '.##########',
  '...........',
]);
const PixelBitmap _gCloud = PixelBitmap(<String>[
  '...........',
  '....####...',
  '..+######..',
  '.+########.',
  '+##########',
  '+##########',
  '.+########.',
  '...........',
  '...........',
]);
const PixelBitmap _gRain = PixelBitmap(<String>[
  '....####...',
  '..+######..',
  '.+########.',
  '+##########',
  '.+########.',
  '...........',
  '.+..+..+...',
  '+..+..+....',
  '...........',
]);
const PixelBitmap _gSnow = PixelBitmap(<String>[
  '....####...',
  '..+######..',
  '.+########.',
  '+##########',
  '.+########.',
  '...........',
  '.+...+...+.',
  '...+...+...',
  '.+...+...+.',
]);
const PixelBitmap _gFog = PixelBitmap(<String>[
  '...........',
  '.#######...',
  '...........',
  '...#######.',
  '...........',
  '#######+++.',
  '...........',
  '..++++###..',
  '...........',
]);
const PixelBitmap _gThunder = PixelBitmap(<String>[
  '....####...',
  '..+######..',
  '.+########.',
  '+##########',
  '.+########.',
  '.....+.....',
  '....++.....',
  '...+++++...',
  '.....+.....',
]);

/// The glyph of a forecast day (or an hour).
PixelBitmap dayGlyph(int code, {bool night = false}) {
  switch (kindForCode(code)) {
    case WeatherKind.clear:
      return night ? _gMoon : _gSun;
    case WeatherKind.partlyCloudy:
      return _gPartly;
    case WeatherKind.overcast:
      return _gCloud;
    case WeatherKind.fog:
      return _gFog;
    case WeatherKind.drizzle:
    case WeatherKind.rain:
    case WeatherKind.heavyRain:
      return _gRain;
    case WeatherKind.snow:
      return _gSnow;
    case WeatherKind.thunder:
      return _gThunder;
  }
}

// Detail glyphs, 9 x 9.
const PixelBitmap detailThermo = PixelBitmap(<String>[
  '...##....',
  '..#..#...',
  '..#..#.+.',
  '..#++#...',
  '..#++#.+.',
  '..#++#...',
  '.#++++#..',
  '.#++++#..',
  '..####...',
]);
const PixelBitmap detailHumidity = PixelBitmap(<String>[
  '....#....',
  '...###...',
  '...###...',
  '..#####..',
  '.###+###.',
  '.##+####.',
  '.##+####.',
  '..#####..',
  '...###...',
]);
const PixelBitmap detailWind = PixelBitmap(<String>[
  '.....##..',
  '......#..',
  '######...',
  '.........',
  '++++++++.',
  '.........',
  '#######..',
  '.......#.',
  '.....##..',
]);
const PixelBitmap detailPrecip = PixelBitmap(<String>[
  '....#....',
  '..#####..',
  '.#######.',
  '#########',
  '....#....',
  '....#....',
  '....#....',
  '.+..#....',
  '..##.....',
]);
const PixelBitmap detailSunrise = PixelBitmap(<String>[
  '....#....',
  '...###...',
  '..#.#.#..',
  '....#....',
  '.+.....+.',
  '...+++...',
  '..+++++..',
  '#########',
  '.........',
]);
const PixelBitmap detailSunset = PixelBitmap(<String>[
  '....#....',
  '....#....',
  '..#.#.#..',
  '...###...',
  '.+..#..+.',
  '...+++...',
  '..+++++..',
  '#########',
  '.........',
]);

/// Paints [bitmap] at [origin] with pixels of [pixel] logical size.
void paintBitmap(
  Canvas canvas,
  PixelBitmap bitmap,
  Offset origin,
  double pixel,
  Color main, {
  Color? second,
}) {
  final Path a = Path();
  final Path b = Path();
  for (int y = 0; y < bitmap.height; y++) {
    final String row = bitmap.rows[y];
    for (int x = 0; x < row.length; x++) {
      final String c = row[x];
      if (c == '.' || c == ' ') continue;
      final Rect r = Rect.fromLTWH(
        origin.dx + x * pixel,
        origin.dy + y * pixel,
        pixel,
        pixel,
      );
      (c == '+' ? b : a).addRect(r);
    }
  }
  final Paint p = Paint()..isAntiAlias = false;
  canvas.drawPath(b, p..color = second ?? main.withValues(alpha: 0.55));
  canvas.drawPath(a, p..color = main);
}

/// A pixel icon as a widget.
class PixelIcon extends StatelessWidget {
  const PixelIcon(
    this.bitmap, {
    super.key,
    required this.pixel,
    required this.color,
    this.second,
  });

  final PixelBitmap bitmap;
  final double pixel;
  final Color color;
  final Color? second;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: bitmap.width * pixel,
      height: bitmap.height * pixel,
      child: CustomPaint(painter: _BitmapPainter(bitmap, pixel, color, second)),
    );
  }
}

class _BitmapPainter extends CustomPainter {
  const _BitmapPainter(this.bitmap, this.pixel, this.color, this.second);

  final PixelBitmap bitmap;
  final double pixel;
  final Color color;
  final Color? second;

  @override
  void paint(Canvas canvas, Size size) =>
      paintBitmap(canvas, bitmap, Offset.zero, pixel, color, second: second);

  @override
  bool shouldRepaint(_BitmapPainter old) =>
      old.bitmap != bitmap ||
      old.pixel != pixel ||
      old.color != color ||
      old.second != second;
}
