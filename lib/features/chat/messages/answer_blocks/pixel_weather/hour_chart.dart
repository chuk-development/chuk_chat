// The 24 hour bars under the scene, with the knob on the selected hour.
// Tap or drag along the bars to move it.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_icons.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_data.dart';
import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/weather_mood.dart';

/// The chart's height in grid pixels.
const double kChartRows = 39;

/// The centre of slot [i] in grid pixels.
double slotCenter(int i) => 13.5 + i * 5.75;

/// The slot nearest to [gridX].
int slotAt(double gridX) => ((gridX - 13.5) / 5.75).round().clamp(0, 23);

/// Bars, knob and labels. [unit] is one grid pixel in logical pixels.
class HourChart extends StatelessWidget {
  const HourChart({
    super.key,
    required this.slots,
    required this.selected,
    required this.onSelect,
    required this.unit,
    required this.mood,
    required this.knob,
    required this.hourLabel,
    required this.axisLabel,
    required this.textStyle,
  });

  final List<HourSlot> slots;
  final int selected;
  final ValueChanged<int> onSelect;
  final double unit;
  final Mood mood;
  final PixelBitmap knob;

  /// The label above the knob.
  final String hourLabel;

  /// The label under slot i, or null.
  final String? Function(int i) axisLabel;
  final TextStyle textStyle;

  void _pick(Offset local) {
    final int i = slotAt(local.dx / unit);
    if (i != selected) {
      HapticFeedback.selectionClick();
      onSelect(i);
    }
  }

  @override
  Widget build(BuildContext context) {
    final double u = unit;
    final double labelSize = math.max(9, 4.3 * u);
    final double hourSize = math.max(10.5, 4.9 * u);
    final TextStyle axis = textStyle.copyWith(
      fontSize: labelSize,
      color: mood.axis,
      height: 1,
    );
    final TextStyle hour = textStyle.copyWith(
      fontSize: hourSize,
      color: mood.text,
      height: 1,
    );
    final double w = 160 * u;
    final double knobX = slotCenter(selected) * u;
    return SizedBox(
      width: w,
      height: kChartRows * u,
      child: GestureDetector(
        key: const ValueKey<String>('pixel-weather-scrubber'),
        behavior: HitTestBehavior.opaque,
        onTapDown: (TapDownDetails d) => _pick(d.localPosition),
        onHorizontalDragStart: (DragStartDetails d) => _pick(d.localPosition),
        onHorizontalDragUpdate: (DragUpdateDetails d) => _pick(d.localPosition),
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Positioned.fill(
              child: CustomPaint(
                painter: HourBarsPainter(
                  slots: slots,
                  selected: selected,
                  unit: u,
                  mood: mood,
                  knob: knob,
                ),
              ),
            ),
            _centered(
              x: knobX,
              top: 1 * u,
              width: 30 * u,
              maxX: w,
              child: Text(
                hourLabel,
                key: const ValueKey<String>('pixel-weather-hour'),
                style: hour,
                maxLines: 1,
                textAlign: TextAlign.center,
                overflow: TextOverflow.visible,
                softWrap: false,
              ),
            ),
            for (int i = 0; i < slots.length; i++)
              if (axisLabel(i) case final String label)
                _centered(
                  x: slotCenter(i) * u,
                  top: 31.2 * u,
                  width: 24 * u,
                  maxX: w,
                  child: Text(
                    label,
                    style: axis,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                    textAlign: TextAlign.center,
                  ),
                ),
          ],
        ),
      ),
    );
  }

  /// [child] centred on [x]. The box may stick out past the edge; the text
  /// in it is narrower than the box.
  Widget _centered({
    required double x,
    required double top,
    required double width,
    required double maxX,
    required Widget child,
  }) {
    return Positioned(
      left: x - width / 2,
      top: top,
      width: width,
      child: Center(child: child),
    );
  }
}

/// The bars and the knob. The Home page draws its chart with it too
/// (lib/features/home/render/home_weather_view.dart).
class HourBarsPainter extends CustomPainter {
  HourBarsPainter({
    required this.slots,
    required this.selected,
    required this.unit,
    required this.mood,
    required this.knob,
  });

  final List<HourSlot> slots;
  final int selected;
  final double unit;
  final Mood mood;
  final PixelBitmap knob;

  @override
  void paint(Canvas canvas, Size size) {
    final double u = unit;
    final List<double> temps = <double>[
      for (final HourSlot s in slots) ?s.temp,
    ];
    if (temps.isEmpty) return;
    final double lo = temps.reduce(math.min);
    final double hi = temps.reduce(math.max);
    final double span = hi - lo < 1 ? 1 : hi - lo;
    const double base = 28;
    final Path past = Path();
    final Path future = Path();
    final Path pastDither = Path();
    final Path futureDither = Path();
    for (final HourSlot s in slots) {
      final int i = s.index;
      if (i == selected) continue;
      final double left = (slotCenter(i) - 2).roundToDouble();
      final bool beforeKnob = i < selected;
      final bool stub = (i - selected).abs() == 1;
      final double t = s.temp ?? lo;
      final double h = stub ? 1 : (4 + 12 * (t - lo) / span).roundToDouble();
      final bool wet = kindForCode(s.code).falls || (s.precipProb ?? 0) >= 60;
      if (wet && !stub) {
        // A wet hour is drawn dithered: a checkerboard of the bar colour.
        final Path p = beforeKnob ? pastDither : futureDither;
        for (int y = 0; y < h; y++) {
          for (int x = 0; x < 4; x++) {
            if ((x + y).isEven) {
              p.addRect(
                Rect.fromLTWH((left + x) * u, (base - 1 - y) * u, u, u),
              );
            }
          }
        }
      } else {
        (beforeKnob ? past : future).addRect(
          Rect.fromLTWH(left * u, (base - h) * u, 4 * u, h * u),
        );
      }
    }
    final Paint p = Paint()..isAntiAlias = false;
    canvas.drawPath(past, p..color = mood.barPast);
    canvas.drawPath(pastDither, p..color = mood.barPast);
    canvas.drawPath(future, p..color = mood.barFuture);
    canvas.drawPath(futureDither, p..color = mood.barFuture);
    // The knob, standing on the baseline like a bar.
    final double kx = (slotCenter(selected) - knob.width / 2).roundToDouble();
    final double ky = 18 - (knob.height / 2).roundToDouble();
    paintBitmap(canvas, knob, Offset(kx * u, ky * u), u, mood.text);
  }

  @override
  bool shouldRepaint(HourBarsPainter old) =>
      old.slots != slots ||
      old.selected != selected ||
      old.unit != unit ||
      old.mood != mood ||
      old.knob != knob;
}
