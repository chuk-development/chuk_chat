// Benchmark: what one microphone level update costs on the chat screen
// (CHAT-246, audit item 1).
//
// Before CHAT-246 every PCM chunk called `setState(() {})` on the whole chat
// screen (desktop and phone), and on Linux a 30 ms timer did the same again.
// Now only the level meter listens (`AudioRecordingHandler.levelsListenable`
// on the painter's `repaint:`), so a level repaints the bars and rebuilds no
// widget.
//
// The file name has no `_test` suffix on purpose: `dart tool/fast_test.dart`
// must not run it. Run it with:
//
//   flutter test test/bench/mic_level_rebuild_bench.dart
//
// For each screen it records 120 level updates (one 100 ms PCM chunk each,
// one frame each) twice:
// - old: the chunk plus a rebuild of the screen element (exactly what the
//   old `setState(() {})` in the level callback did);
// - new: the chunk alone.
// It prints the widgets rebuilt per level (Element.rebuild calls, counted by
// `debugOnRebuildDirtyWidget`) and the frame time (wall clock, debug mode:
// a shape, not a device figure).

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/chat/screens/chat_ui_desktop.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_helpers.dart';
import 'package:chuk_chat/features/chat/screens/chat_ui_mobile.dart';
import 'package:chuk_chat/features/chat/composer/audio_recording_handler.dart';
import 'package:chuk_chat/features/agents/thread/agents_chat_core.dart';
import 'package:chuk_chat/core/network/multiplex_session.dart';
import 'package:chuk_chat/features/chat/messages/markdown/markdown_message.dart';
import 'package:chuk_chat/shared/widgets/waveform.dart';

import '../perf/chat_desktop_perf_fixture.dart';
import '../perf/chat_scroll_screen_fixture.dart';
import '../perf/perf_support.dart';

const int _levels = 120;

/// One 100 ms PCM-16 chunk at 16 kHz with peak [amp] (0..1).
Uint8List _chunk(double amp) {
  final ByteData data = ByteData(1600 * 2);
  for (int i = 0; i < 1600; i++) {
    final double v = amp * math.sin(i * 2 * math.pi * 440 / 16000);
    data.setInt16(i * 2, (v * 32767).round(), Endian.little);
  }
  return data.buffer.asUint8List();
}

class _Run {
  final List<int> rebuilds = <int>[];
  final List<double> ms = <double>[];

  String line(String label) {
    final List<int> r = List<int>.of(rebuilds)..sort();
    return '$label: widgets rebuilt per level median ${r[r.length ~/ 2]} '
        'max ${r.last} total ${rebuilds.fold<int>(0, (a, b) => a + b)}; '
        'frame ms median ${median(ms).toStringAsFixed(2)} '
        'max ${ms.reduce(math.max).toStringAsFixed(2)}';
  }
}

Future<_Run> _record(
  WidgetTester tester,
  AudioRecordingHandler handler,
  Element screen, {
  required bool oldPath,
}) async {
  final _Run run = _Run();
  int count = 0;
  debugOnRebuildDirtyWidget = (Element e, bool builtOnce) => count++;
  try {
    for (int i = 0; i < _levels; i++) {
      count = 0;
      handler.debugFeedPcm(_chunk(0.1 + 0.8 * ((i * 7) % 10) / 10));
      if (oldPath) screen.markNeedsBuild();
      final Stopwatch w = Stopwatch()..start();
      await tester.pump(const Duration(milliseconds: 16));
      w.stop();
      run.rebuilds.add(count);
      run.ms.add(w.elapsedMicroseconds / 1000.0);
    }
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return run;
}

Future<void> _bench(
  WidgetTester tester,
  String name,
  Finder screenFinder,
  AudioRecordingHandler Function() handlerOf,
) async {
  final AudioRecordingHandler handler = handlerOf();
  final Element screen = tester.element(screenFinder);
  handler.debugSimulateRecording();
  screen.markNeedsBuild(); // the start of recording: one screen rebuild
  for (int i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(find.byType(LiveWaveform), findsOneWidget);

  // Warm up both paths once, then measure.
  await _record(tester, handler, screen, oldPath: true);
  await _record(tester, handler, screen, oldPath: false);
  final _Run oldRun = await _record(tester, handler, screen, oldPath: true);
  final _Run newRun = await _record(tester, handler, screen, oldPath: false);
  // ignore: avoid_print
  print('[$name] ${oldRun.line('old')}');
  // ignore: avoid_print
  print('[$name] ${newRun.line('new')}');
  // The only rebuilds left are the meter's own elapsed-time label, which
  // ticks every 500 ms (4 widgets, about one frame in 31): not the level.
  final List<int> sorted = List<int>.of(newRun.rebuilds)..sort();
  expect(sorted[sorted.length ~/ 2], 0);
  expect(sorted.last, lessThanOrEqualTo(4));
  await handler.stopRecording();
}

void main() {
  setUp(() async {
    debugAgentsChatCoreOverride = true;
    await resetScreenWorld();
    MessageRenderCache.debugClearShared();
    MarkdownMessage.clearCaches();
  });
  tearDown(() async {
    debugAgentsChatCoreOverride = null;
    removeDesktopPerfChat();
    await MultiplexSession.shutdown();
    await resetScreenWorld();
  });

  testWidgets('desktop chat, 330-row chat open', (WidgetTester tester) async {
    silenceUnrelatedPlugins(tester);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    seedDesktopPerfChat();
    await tester.pumpWidget(desktopPerfScreen());
    for (int i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await _bench(
      tester,
      'desktop',
      find.byType(ChukChatUIDesktop),
      () => tester
          .state<ChukChatUIDesktopState>(find.byType(ChukChatUIDesktop))
          .debugAudioHandler,
    );
    await releaseIdleTimers(tester);
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('phone chat, 330-row chat open', (WidgetTester tester) async {
    silenceUnrelatedPlugins(tester);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    seedDesktopPerfChat();
    await tester.pumpWidget(
      perfApp(
        ChukChatUIMobile(
          onToggleSidebar: () {},
          selectedChatId: desktopPerfChatId,
          onChatIdChanged: (_) {},
          isSidebarExpanded: false,
          showReasoningTokens: false,
          showModelInfo: true,
          showTps: false,
          autoSendVoiceTranscription: false,
        ),
      ),
    );
    for (int i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await _bench(
      tester,
      'phone',
      find.byType(ChukChatUIMobile),
      () => tester
          .state<ChukChatUIMobileState>(find.byType(ChukChatUIMobile))
          .debugAudioHandler,
    );
    await releaseIdleTimers(tester);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
