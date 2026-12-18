/// Waveforms for saved voice messages and live dictation.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

/// Paints [bars] (each 0..1) as rounded vertical bars, colouring everything
/// left of [progress] with [playedColor] and the rest with [restColor].
class WaveformPainter extends CustomPainter {
  WaveformPainter({
    required this.bars,
    required this.progress,
    required this.playedColor,
    required this.restColor,
    this.barWidth = 3.0,
  });

  final List<double> bars;

  /// 0..1. Pass 1 to paint every bar in [playedColor] (a live level meter).
  final double progress;
  final Color playedColor;
  final Color restColor;
  final double barWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final int n = bars.length;
    if (n == 0) return;
    final double gap = n == 1 ? 0 : (size.width - n * barWidth) / (n - 1);
    final Paint paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = barWidth;
    final double mid = size.height / 2;
    for (int i = 0; i < n; i++) {
      final double x = barWidth / 2 + i * (barWidth + gap);
      final double h = (bars[i] * size.height).clamp(4.0, size.height);
      paint.color = (i + 0.5) / n <= progress ? playedColor : restColor;
      canvas.drawLine(Offset(x, mid - h / 2), Offset(x, mid + h / 2), paint);
    }
  }

  @override
  bool shouldRepaint(WaveformPainter old) =>
      old.progress != progress ||
      old.playedColor != playedColor ||
      old.restColor != restColor ||
      !listEquals(old.bars, bars);
}

/// Live dictation. Each bar spans the same time interval at every width.
/// New speech enters at the right. Older speech fades toward the left.
class LiveWaveform extends StatelessWidget {
  const LiveWaveform({
    super.key,
    required this.levels,
    required this.color,
    this.barCount,
    this.height = 26,
    this.barWidth = 3.0,
    this.barSpacing = 6.0,
    this.repaint,
  });

  final List<double> levels;

  /// When set, [levels] is read at paint time and the meter repaints each
  /// time this fires: a new level costs one paint and no widget rebuild.
  /// The recorder changes [levels] in place, so the painter always sees the
  /// newest buffer.
  final Listenable? repaint;
  final Color color;
  final int? barCount;
  final double height;
  final double barWidth;

  /// Distance from one bar to the next when [barCount] is not given.
  final double barSpacing;

  /// A quiet floor below -56 dB and a soft ceiling near -8 dB leave
  /// room for both quiet syllables and peaks without amplifying room noise.
  static List<double> liveBars(List<double> levels, int count) {
    final bars = List<double>.filled(count, 0);
    final offset = levels.length - count;
    double envelope = 0;
    for (int i = math.max(0, -offset); i < count; i++) {
      final level = levels[offset + i];
      final target = level <= 0.0016
          ? 0.0
          : ((20 * math.log(level) / math.ln10 + 56) / 48).clamp(0.0, 1.0);
      // Fast onset and a short decay soften gaps between syllables.
      envelope = math.max(target, envelope * 0.62);
      bars[i] = envelope < 0.04 ? 0 : envelope;
    }
    return bars;
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    width: double.infinity,
    child: RepaintBoundary(
      child: CustomPaint(
        painter: _LiveLevelsPainter(
          levels: levels,
          count: barCount,
          color: color,
          barWidth: barWidth,
          spacing: barSpacing,
          repaint: repaint,
        ),
      ),
    ),
  );
}

class _LiveLevelsPainter extends CustomPainter {
  _LiveLevelsPainter({
    required this.levels,
    required this.count,
    required this.color,
    required this.barWidth,
    required this.spacing,
    required super.repaint,
  });

  final List<double> levels;
  final int? count;
  final Color color;
  final double barWidth;
  final double spacing;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final n = count ?? math.max(1, (size.width / spacing).floor());
    if (n <= 0) return;
    final bars = LiveWaveform.liveBars(levels, n);
    final step = size.width / n;
    final stroke = math.min(barWidth, math.min(size.height, step * 0.6));
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = stroke;
    final mid = size.height / 2;
    for (int i = 0; i < n; i++) {
      final x = (i + 0.5) * step;
      final level = bars[i];
      final fade = 0.35 + 0.65 * (i + 1) / n;
      paint.color = color.withValues(
        alpha: color.a * fade * (level == 0 ? 0.36 : 1),
      );
      if (level == 0) {
        canvas.drawCircle(Offset(x, mid), stroke * 0.4, paint);
      } else {
        final dy = level * (size.height - stroke) / 2;
        canvas.drawLine(Offset(x, mid - dy), Offset(x, mid + dy), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_LiveLevelsPainter old) =>
      !identical(old.levels, levels) ||
      old.count != count ||
      old.color != color ||
      old.spacing != spacing ||
      old.barWidth != barWidth;
}
