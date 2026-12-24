// The big chunky temperature: digits drawn as thick strokes rasterised onto
// a coarse pixel grid (so diagonals step and corners chip like the
// reference), with a drop shadow, and a short glitchy pixel scramble when
// the number changes.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/scene_renderer.dart'
    show hash2;

/// A glyph bitmap in font pixels.
class PixelGlyph {
  const PixelGlyph(this.width, this.height, this.bits);

  final int width;
  final int height;
  final List<bool> bits;

  bool at(int x, int y) =>
      x >= 0 && y >= 0 && x < width && y < height && bits[y * width + x];
}

/// The glyph box: centre lines live in 0..10 x 0..26, the stroke is 4 font
/// pixels wide, so a digit is 14 x 30 font pixels.
const double _stroke = 2.05;
const int kDigitW = 14;
const int kGlyphH = 30;

typedef _Seg = List<Offset>;

const Map<String, List<_Seg>> _lines = <String, List<_Seg>>{
  '0': <_Seg>[
    <Offset>[
      Offset(0, 0),
      Offset(10, 0),
      Offset(10, 26),
      Offset(0, 26),
      Offset(0, 0),
    ],
  ],
  '1': <_Seg>[
    <Offset>[Offset(1.5, 3), Offset(5, 0), Offset(5, 26)],
    <Offset>[Offset(0.5, 26), Offset(9.5, 26)],
  ],
  '2': <_Seg>[
    <Offset>[
      Offset(0, 2),
      Offset(0, 0),
      Offset(10, 0),
      Offset(10, 12),
      Offset(0, 14),
      Offset(0, 26),
      Offset(10, 26),
    ],
  ],
  '3': <_Seg>[
    <Offset>[Offset(0, 0), Offset(10, 0), Offset(10, 26), Offset(0, 26)],
    <Offset>[Offset(3, 13), Offset(10, 13)],
  ],
  '4': <_Seg>[
    <Offset>[Offset(6, 0), Offset(0, 17), Offset(10.5, 17)],
    <Offset>[Offset(8, 7), Offset(8, 26)],
  ],
  '5': <_Seg>[
    <Offset>[
      Offset(10, 0),
      Offset(0, 0),
      Offset(0, 12),
      Offset(10, 12),
      Offset(10, 26),
      Offset(0, 26),
    ],
  ],
  '6': <_Seg>[
    <Offset>[
      Offset(10, 0),
      Offset(0, 0),
      Offset(0, 26),
      Offset(10, 26),
      Offset(10, 13),
      Offset(0, 13),
    ],
  ],
  '7': <_Seg>[
    <Offset>[
      Offset(0, 3),
      Offset(0, 0),
      Offset(10, 0),
      Offset(10, 4),
      Offset(4, 26),
    ],
  ],
  '8': <_Seg>[
    <Offset>[
      Offset(1, 0),
      Offset(9, 0),
      Offset(9, 12),
      Offset(1, 12),
      Offset(1, 0),
    ],
    <Offset>[
      Offset(0, 13),
      Offset(10, 13),
      Offset(10, 26),
      Offset(0, 26),
      Offset(0, 13),
    ],
  ],
  '9': <_Seg>[
    <Offset>[
      Offset(10, 13),
      Offset(0, 13),
      Offset(0, 0),
      Offset(10, 0),
      Offset(10, 26),
      Offset(0, 26),
    ],
  ],
  '-': <_Seg>[
    <Offset>[Offset(1, 14), Offset(8, 14)],
  ],
};

double _distToSeg(Offset p, Offset a, Offset b) {
  final Offset ab = b - a;
  final double len2 = ab.dx * ab.dx + ab.dy * ab.dy;
  double t = len2 == 0
      ? 0
      : ((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / len2;
  t = t.clamp(0.0, 1.0);
  return (p - (a + ab * t)).distance;
}

final Map<String, PixelGlyph> _glyphCache = <String, PixelGlyph>{};

/// The bitmap of one character ('0'-'9', '-', '°').
PixelGlyph pixelGlyph(String ch) {
  return _glyphCache.putIfAbsent(ch, () {
    if (ch == '°') return _degree();
    final List<_Seg>? segs = _lines[ch];
    final int w = ch == '-' ? 13 : kDigitW;
    final List<bool> bits = List<bool>.filled(w * kGlyphH, false);
    if (segs != null) {
      for (int y = 0; y < kGlyphH; y++) {
        for (int x = 0; x < w; x++) {
          final Offset p = Offset(x + 0.5 - 2, y + 0.5 - 2);
          double best = double.infinity;
          for (final _Seg s in segs) {
            for (int i = 1; i < s.length; i++) {
              best = math.min(best, _distToSeg(p, s[i - 1], s[i]));
            }
          }
          bits[y * w + x] = best <= _stroke;
        }
      }
    }
    return PixelGlyph(w, kGlyphH, List<bool>.unmodifiable(bits));
  });
}

PixelGlyph _degree() {
  const int w = 12;
  final List<bool> bits = List<bool>.filled(w * kGlyphH, false);
  const double cx = 6;
  const double cy = 6;
  for (int y = 0; y < 13; y++) {
    for (int x = 0; x < w; x++) {
      final double d = math.sqrt(
        math.pow(x + 0.5 - cx, 2) + math.pow(y + 0.5 - cy, 2),
      );
      bits[y * w + x] = d <= 5.6 && d >= 2.4;
    }
  }
  return PixelGlyph(w, kGlyphH, List<bool>.unmodifiable(bits));
}

/// A string of glyphs laid out with a 3 px gap, as one bitmap.
PixelGlyph layoutPixelText(String text) {
  final List<PixelGlyph> gs = <PixelGlyph>[
    for (final int r in text.runes)
      if (_lines.containsKey(String.fromCharCode(r)) ||
          String.fromCharCode(r) == '°')
        pixelGlyph(String.fromCharCode(r)),
  ];
  if (gs.isEmpty) return const PixelGlyph(0, kGlyphH, <bool>[]);
  const int gap = 3;
  final int w =
      gs.fold<int>(0, (int a, PixelGlyph g) => a + g.width) +
      gap * (gs.length - 1);
  final List<bool> bits = List<bool>.filled(w * kGlyphH, false);
  int ox = 0;
  for (final PixelGlyph g in gs) {
    for (int y = 0; y < kGlyphH; y++) {
      for (int x = 0; x < g.width; x++) {
        if (g.at(x, y)) bits[y * w + ox + x] = true;
      }
    }
    ox += g.width + gap;
  }
  return PixelGlyph(w, kGlyphH, bits);
}

/// "17°", "-3°": the temperature as the card prints it.
String temperatureLabel(double? t) => t == null ? '–' : '${t.round()}°';

/// The big pixel temperature. [value] changes play a short scramble.
class PixelTemperature extends StatefulWidget {
  const PixelTemperature({
    super.key,
    required this.value,
    required this.pixel,
    required this.color,
    required this.shadow,
    this.textKey,
    this.animate = true,
  });

  /// Already formatted, e.g. "17°".
  final String value;

  /// The size of one font pixel in logical pixels.
  final double pixel;
  final Color color;
  final Color shadow;

  /// Key of the (invisible) text that carries the value for screen readers
  /// and finders.
  final Key? textKey;
  final bool animate;

  @override
  State<PixelTemperature> createState() => _PixelTemperatureState();
}

class _PixelTemperatureState extends State<PixelTemperature>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
    value: 1,
  );
  String _from = '';
  int _seed = 1;

  @override
  void didUpdateWidget(PixelTemperature old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) {
      _from = old.value;
      _seed++;
      if (widget.animate) {
        _ctl.forward(from: 0);
      } else {
        _ctl.value = 1;
      }
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final PixelGlyph to = layoutPixelText(widget.value);
    final PixelGlyph from = layoutPixelText(_from);
    final int w = math.max(to.width, from.width);
    // One extra pixel for the shadow.
    final Size size = Size(
      (w + 1) * widget.pixel,
      (kGlyphH + 1) * widget.pixel,
    );
    return SizedBox.fromSize(
      size: size,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          RepaintBoundary(
            child: CustomPaint(
              painter: _TempPainter(
                from: from,
                to: to,
                t: _ctl,
                pixel: widget.pixel,
                color: widget.color,
                shadow: widget.shadow,
                seed: _seed,
              ),
            ),
          ),
          // The value as text: invisible, read by screen readers.
          Align(
            alignment: Alignment.topRight,
            child: Text(
              widget.value,
              key: widget.textKey,
              maxLines: 1,
              textScaler: TextScaler.noScaling,
              style: const TextStyle(color: Color(0x00000000), fontSize: 10),
            ),
          ),
        ],
      ),
    );
  }
}

class _TempPainter extends CustomPainter {
  _TempPainter({
    required this.from,
    required this.to,
    required this.t,
    required this.pixel,
    required this.color,
    required this.shadow,
    required this.seed,
  }) : super(repaint: t);

  final PixelGlyph from;
  final PixelGlyph to;
  final Animation<double> t;
  final double pixel;
  final Color color;
  final Color shadow;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final double p = t.value;
    final int w = math.max(from.width, to.width);
    // Right aligned: both strings end at the same x.
    final int ofTo = w - to.width;
    final int ofFrom = w - from.width;
    // The scramble moves in steps, like a low frame rate glitch.
    final int step = (p * 9).floor();
    final bool done = p >= 1;
    final Path fill = Path();
    for (int y = 0; y < kGlyphH; y++) {
      int shift = 0;
      if (!done && hash2(y ~/ 3, step, seed) < 0.22 * (1 - p) + 0.08) {
        shift = (hash2(y ~/ 3, step, seed + 1) * 7).round() - 3;
      }
      int runStart = -1;
      for (int x = 0; x <= w; x++) {
        bool on = false;
        if (x < w) {
          final bool a = to.at(x - ofTo + shift, y);
          if (done) {
            on = a;
          } else {
            final bool b = from.at(x - ofFrom + shift, y);
            final double r = hash2(x ~/ 2, y ~/ 2, seed * 31 + step);
            on = r < p ? a : b;
            // Stray bars while it scrambles.
            if (!on && hash2(x, y ~/ 2, seed + step * 7) > 0.985 - 0.04 * p) {
              on = a || b;
            }
          }
        }
        if (on && runStart < 0) runStart = x;
        if (!on && runStart >= 0) {
          fill.addRect(
            Rect.fromLTRB(
              runStart * pixel,
              y * pixel,
              x * pixel,
              (y + 1) * pixel,
            ),
          );
          runStart = -1;
        }
      }
    }
    final Paint paint = Paint()..isAntiAlias = false;
    canvas.drawPath(fill.shift(Offset(pixel, pixel)), paint..color = shadow);
    canvas.drawPath(fill, paint..color = color);
  }

  @override
  bool shouldRepaint(_TempPainter old) =>
      old.from != from ||
      old.to != to ||
      old.pixel != pixel ||
      old.color != color ||
      old.shadow != shadow ||
      old.seed != seed;
}
