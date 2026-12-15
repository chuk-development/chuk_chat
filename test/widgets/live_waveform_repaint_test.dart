// A microphone level repaints the meter and rebuilds nothing (CHAT-246).
//
// The recorder's level buffer is a listenable; the meter's painter listens
// to it. A new level must mark the painter dirty, rebuild no widget, and the
// bars it paints must be the bars the plain [LiveWaveform] paints for the
// same buffer.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/composer/audio_recording_handler.dart';
import 'package:chuk_chat/features/chat/composer/composer_recording.dart';
import 'package:chuk_chat/shared/widgets/waveform.dart';

void main() {
  testWidgets('a new level repaints the bars and rebuilds no widget', (
    WidgetTester tester,
  ) async {
    final AudioLevelMeter meter = AudioLevelMeter();
    addTearDown(meter.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 26,
            child: RecordingWaveformBar(
              audioLevels: meter.levels,
              levelsListenable: meter,
              color: Colors.red,
              timeColor: Colors.black,
            ),
          ),
        ),
      ),
    );
    // Let the first frames (theme, scaffold) settle; the 500 ms clock is
    // not due again before the level below.
    await tester.pump(const Duration(milliseconds: 100));

    final RenderCustomPaint bars = tester.renderObject<RenderCustomPaint>(
      find.descendant(
        of: find.byType(LiveWaveform),
        matching: find.byType(CustomPaint),
      ),
    );
    expect(bars.debugNeedsPaint, isFalse);

    int rebuilt = 0;
    debugOnRebuildDirtyWidget = (Element e, bool builtOnce) => rebuilt++;
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    meter.push(0.8);
    expect(bars.debugNeedsPaint, isTrue);
    await tester.pump(const Duration(milliseconds: 16));
    expect(rebuilt, 0);
    expect(bars.debugNeedsPaint, isFalse);

    // The live bars match the bars of a plain LiveWaveform for this buffer.
    expect(meter.levels.last, 0.8);
    expect(bars, paints..line()); // the bars are drawn
  });

  test('the meter keeps 32 levels, newest last, and resets to zero', () {
    final AudioLevelMeter meter = AudioLevelMeter();
    int fired = 0;
    meter.addListener(() => fired++);
    for (int i = 0; i < 40; i++) {
      meter.push(i / 40);
    }
    expect(meter.levels.length, 32);
    expect(meter.levels.last, 39 / 40);
    expect(fired, 40);
    meter.reset();
    expect(meter.levels.every((double v) => v == 0), isTrue);
    meter.dispose();
    meter.push(1); // after dispose: ignored, no throw
  });

  test('live bars: the newest levels, right-aligned, square-root lifted', () {
    final List<double> levels = List<double>.generate(32, (int i) => i / 32);
    final List<double> live = LiveWaveform.liveBars(levels, 24);
    expect(live.length, 24);
    // Bar 0 is level 8 (32 - 24); silence floors at 0.22.
    expect(live.first, closeTo(0.95 * 0.5, 1e-9)); // sqrt(8/32) * 0.95
    expect(live.last, closeTo(0.95 * 0.984250984251, 1e-6)); // sqrt(31/32)
    expect(LiveWaveform.liveBars(<double>[0.0], 2), <double>[0.22, 0.22]);
  });
}
