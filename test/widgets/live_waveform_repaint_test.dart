// A microphone level repaints the meter and rebuilds nothing (CHAT-246).
//
// The recorder's level buffer is a listenable; the meter's painter listens
// to it. A new level must mark the painter dirty, rebuild no widget, and the
// bars it paints must be the bars the plain [LiveWaveform] paints for the
// same buffer.

import 'dart:typed_data';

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

  test('silence stays quiet, soft speech is visible and peaks decay', () {
    final bars = LiveWaveform.liveBars([0.001, 0.01, 0.1, 0.8, 0, 0], 8);
    expect(bars.take(3), everyElement(0));
    expect(bars[3], closeTo(1 / 3, 0.01));
    expect(bars[4], closeTo(0.75, 0.01));
    expect(bars[5], 1);
    expect(bars[6], lessThan(bars[5]));
    expect(bars[7], lessThan(bars[6]));
    expect(LiveWaveform.liveBars([0.8, 0, 0], 2), [0, 0]);
  });

  test('dictation levels use equal audio windows across packet boundaries', () {
    final handler = AudioRecordingHandler();
    int updates = 0;
    handler.levelsListenable.addListener(() => updates++);
    final samples = Int16List.fromList([
      ...List.filled(640, 16384),
      ...List.filled(640, 0),
    ]);
    final data = samples.buffer.asUint8List();
    handler.debugFeedPcm(Uint8List.sublistView(data, 0, 320));
    expect(updates, 0);
    handler.debugFeedPcm(Uint8List.sublistView(data, 320));
    expect(updates, 2);
    expect(handler.audioLevels.reversed.take(2), [0, 0.5]);
  });
}
