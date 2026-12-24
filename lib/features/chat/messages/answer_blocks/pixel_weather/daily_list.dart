// The forecast days in the pixel style: day, pixel glyph, rain chance, the
// low, a pixel range bar on the week's scale, the high.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_icons.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_mood.dart';

/// One row of the list.
class PixelDayRow {
  const PixelDayRow({
    required this.label,
    required this.code,
    this.min,
    this.max,
    this.precipProb,
  });

  final String label;
  final int code;
  final double? min;
  final double? max;
  final double? precipProb;
}

String _deg(double? v) => v == null ? '–' : '${v.round()}°';

class PixelDailyList extends StatelessWidget {
  const PixelDailyList({
    super.key,
    required this.days,
    required this.mood,
    this.pixel = 2,
    this.dense = false,
  });

  final List<PixelDayRow> days;
  final Mood mood;

  /// One icon pixel in logical pixels.
  final double pixel;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final List<double> lows = <double>[
      for (final PixelDayRow d in days) ?d.min,
    ];
    final List<double> highs = <double>[
      for (final PixelDayRow d in days) ?d.max,
    ];
    final double lo = lows.isEmpty ? 0 : lows.reduce(math.min);
    final double hi = highs.isEmpty ? 1 : highs.reduce(math.max);
    final TextStyle base =
        (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
          color: mood.text,
          fontWeight: FontWeight.w500,
        );
    final Color dim = Color.lerp(mood.text, mood.ground, 0.4)!;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (int i = 0; i < days.length; i++)
          Padding(
            padding: EdgeInsets.symmetric(vertical: dense ? 5 : 8),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: dense ? 44 : 64,
                  child: Text(
                    days[i].label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: base,
                  ),
                ),
                PixelIcon(
                  dayGlyph(days[i].code),
                  pixel: pixel,
                  color: mood.text,
                  second: mood.barPast,
                ),
                SizedBox(
                  width: dense ? 34 : 44,
                  child: Text(
                    (days[i].precipProb ?? 0) >= 20
                        ? '${days[i].precipProb!.round()}%'
                        : '',
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    style: base.copyWith(
                      color: mood.barPast,
                      fontSize: (base.fontSize ?? 14) * 0.86,
                    ),
                  ),
                ),
                SizedBox(
                  width: 40,
                  child: Text(
                    _deg(days[i].min),
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    style: base.copyWith(color: dim),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SizedBox(
                    height: pixel * 4,
                    child: CustomPaint(
                      painter: _RangePainter(
                        lo: lo,
                        hi: hi,
                        from: days[i].min,
                        to: days[i].max,
                        pixel: pixel,
                        track: Color.lerp(mood.ground, mood.text, 0.1)!,
                        fill: mood.barPast,
                        end: mood.barFuture,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 36,
                  child: Text(_deg(days[i].max), maxLines: 1, style: base),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _RangePainter extends CustomPainter {
  const _RangePainter({
    required this.lo,
    required this.hi,
    required this.from,
    required this.to,
    required this.pixel,
    required this.track,
    required this.fill,
    required this.end,
  });

  final double lo;
  final double hi;
  final double? from;
  final double? to;
  final double pixel;
  final Color track;
  final Color fill;
  final Color end;

  @override
  void paint(Canvas canvas, Size size) {
    final int cols = (size.width / pixel).floor();
    if (cols <= 0) return;
    final double top = (size.height - pixel * 2) / 2;
    final Paint p = Paint()..isAntiAlias = false;
    // A dotted track.
    final Path t = Path();
    for (int x = 0; x < cols; x += 2) {
      t.addRect(Rect.fromLTWH(x * pixel, top + pixel * 0.5, pixel, pixel));
    }
    canvas.drawPath(t, p..color = track);
    final double? a = from;
    final double? b = to;
    if (a == null || b == null) return;
    final double span = hi - lo <= 0 ? 1 : hi - lo;
    final int x0 = (((a - lo) / span) * (cols - 1)).round().clamp(0, cols - 1);
    final int x1 = math.max(
      x0 + 2,
      (((b - lo) / span) * (cols - 1)).round().clamp(0, cols),
    );
    final Path f = Path();
    final Path e = Path();
    for (int x = x0; x < x1 && x < cols; x++) {
      for (int y = 0; y < 2; y++) {
        // Dithered ends, solid middle.
        final bool edge = x - x0 < 2 || x1 - x <= 2;
        if (edge && (x + y).isOdd) continue;
        (x > (x0 + x1) / 2 ? e : f).addRect(
          Rect.fromLTWH(x * pixel, top + y * pixel, pixel, pixel),
        );
      }
    }
    canvas.drawPath(f, p..color = fill);
    canvas.drawPath(e, p..color = Color.lerp(fill, end, 0.5)!);
  }

  @override
  bool shouldRepaint(_RangePainter old) =>
      old.from != from ||
      old.to != to ||
      old.lo != lo ||
      old.hi != hi ||
      old.fill != fill ||
      old.track != track;
}
