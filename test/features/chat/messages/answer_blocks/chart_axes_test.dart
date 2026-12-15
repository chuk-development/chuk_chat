import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/chart_axes.dart';

void main() {
  const color = Color(0xff333333);

  test('category label density follows the number of labels', () {
    final axes = ChartAxes.categories(
      color,
      List.generate(25, (i) => '$i'),
      yInterval: 2,
    );
    expect(axes.bottomTitles.sideTitles.interval, 3);
    expect(axes.bottomTitles.sideTitles.reservedSize, 32);
    expect(axes.leftTitles.sideTitles.interval, 2);
    expect(axes.topTitles.sideTitles.showTitles, isFalse);
    expect(axes.rightTitles.sideTitles.showTitles, isFalse);
  });

  test('unlabeled lines reserve space without drawing category labels', () {
    final axes = ChartAxes.categories(
      color,
      const [],
      yInterval: 1,
      unlabeledPointCount: 45,
    );
    expect(axes.bottomTitles.sideTitles.showTitles, isFalse);
    expect(axes.bottomTitles.sideTitles.interval, 5);
  });

  test('scatter axes reserve distinct widths and automatic intervals', () {
    final axes = ChartAxes.scatter(color);
    expect(axes.bottomTitles.sideTitles.reservedSize, 30);
    expect(axes.leftTitles.sideTitles.reservedSize, 40);
    expect(axes.leftTitles.sideTitles.interval, isNull);
  });

  test('tick spacing stays positive at the limits of double precision', () {
    for (final range in [0.0, double.minPositive, double.infinity]) {
      expect(ChartAxes.niceInterval(range), 1);
    }
    expect(ChartAxes.niceInterval(100), 20);
  });
}
