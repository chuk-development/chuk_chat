import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/widgets.dart';

/// Axis spacing and labels shared by the Cartesian answer charts.
abstract final class ChartAxes {
  /// Pick a "nice" axis interval covering the given range with ~targetTicks
  /// labels — avoids fl_chart drawing crowded labels like 14 / 14.5 next to
  /// each other when the data range is small.
  static double niceInterval(double range, {int targetTicks = 5}) {
    if (range <= 0 || !range.isFinite) return 1;
    final raw = range / targetTicks;
    if (raw == 0) return 1;
    final exponent = (math.log(raw) / math.ln10).floor();
    final pow10 = math.pow(10, exponent).toDouble();
    if (pow10 == 0) return 1;
    final mantissa = raw / pow10;
    double nice;
    if (mantissa < 1.5) {
      nice = 1;
    } else if (mantissa < 3) {
      nice = 2;
    } else if (mantissa < 7) {
      nice = 5;
    } else {
      nice = 10;
    }
    return nice * pow10;
  }

  /// Format axis values compactly: 15000 -> "15.0K", 2000000 -> "2.0M", etc.
  static String formatValue(double value) {
    if (value == 0) return '0';
    final abs = value.abs();
    if (abs >= 1e12) return '${(value / 1e12).toStringAsFixed(1)}T';
    if (abs >= 1e9) return '${(value / 1e9).toStringAsFixed(1)}B';
    if (abs >= 1e6) return '${(value / 1e6).toStringAsFixed(1)}M';
    if (abs >= 1e4) return '${(value / 1e3).toStringAsFixed(1)}K';
    if (value % 1 == 0) return value.toInt().toString();
    if (abs >= 100) return value.toStringAsFixed(0);
    if (abs >= 10) return value.toStringAsFixed(1);
    return value.toStringAsFixed(2);
  }

  static FlTitlesData categories(
    Color color,
    List<String> labels, {
    required double yInterval,
    int? unlabeledPointCount,
  }) {
    final count = labels.isNotEmpty ? labels.length : unlabeledPointCount ?? 0;
    return _titles(
      bottom: AxisTitles(
        sideTitles: SideTitles(
          showTitles: labels.isNotEmpty || unlabeledPointCount == null,
          interval: count <= 12 ? 1 : (count / 10).ceilToDouble(),
          reservedSize: count > 20 ? 32 : 24,
          getTitlesWidget: (value, _) {
            final index = value.toInt();
            if (index < 0 || index >= labels.length) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Transform.rotate(
                angle: count > 20 ? -0.5 : 0,
                child: Text(
                  labels[index],
                  style: TextStyle(fontSize: count > 50 ? 8 : 10, color: color),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            );
          },
        ),
      ),
      left: _numbers(color, 48, formatValue, interval: yInterval),
    );
  }

  static FlTitlesData scatter(Color color) {
    String label(double value) =>
        value % 1 == 0 ? value.toInt().toString() : value.toStringAsFixed(1);
    return _titles(
      bottom: _numbers(color, 30, label),
      left: _numbers(color, 40, label),
    );
  }

  static AxisTitles _numbers(
    Color color,
    double size,
    String Function(double) label, {
    double? interval,
  }) => AxisTitles(
    sideTitles: SideTitles(
      showTitles: true,
      interval: interval,
      reservedSize: size,
      getTitlesWidget: (value, _) =>
          Text(label(value), style: TextStyle(fontSize: 10, color: color)),
    ),
  );

  static FlTitlesData _titles({
    required AxisTitles bottom,
    required AxisTitles left,
  }) {
    const hidden = AxisTitles(sideTitles: SideTitles(showTitles: false));
    return FlTitlesData(
      topTitles: hidden,
      rightTitles: hidden,
      bottomTitles: bottom,
      leftTitles: left,
    );
  }
}
