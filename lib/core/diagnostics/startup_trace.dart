// lib/core/diagnostics/startup_trace.dart
//
// Cold-start timing marks for the start-up benchmark
// (`scripts/bench_startup.sh`, Plane CHAT-227).
//
// Everything here is behind the compile-time flag `STARTUP_TRACE`. A normal
// build (debug, profile or release) has the flag off, so every call is a
// constant `if (false)` and the compiler drops it. A bench build passes
// `--dart-define=STARTUP_TRACE=true` and prints one line per phase:
//
//   CHUK_STARTUP <phase> <microseconds since the Unix epoch>
//
// plus `CHUK_FRAME <build start> <build us> <raster us>` per early frame and
// `CHUK_STALL <start> <length us> <last mark>` for each stretch of 8 ms or
// more in which the main isolate ran no timer. "usable" is the end of the
// first frame that holds the signed-in shell (chat list + composer) with the
// chat rows loaded, "usable_raster" the end of its raster.
//
// The lines carry phase names and times only: no content, no ids, no tokens.
// The bench script takes its own epoch time just before it starts the
// process, so the first number is "process start to Dart main".

import 'dart:async';
import 'dart:developer' show Timeline;
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:chuk_chat/features/chat/storage/chat_storage_state.dart';
import 'package:chuk_chat/core/diagnostics/startup_trace_exit.dart';

/// True only in a bench build (`--dart-define=STARTUP_TRACE=true`).
const bool kStartupTrace = bool.fromEnvironment('STARTUP_TRACE');

class StartupTrace {
  StartupTrace._();

  static bool _shellSeen = false;
  static String _lastMark = '';
  static Timer? _stallTimer;
  static bool _usableSeen = false;

  /// Prints one phase mark. A no-op outside a bench build.
  static void mark(String phase) {
    if (!kStartupTrace) return;
    _lastMark = phase;
    startupTraceWrite(
      'CHUK_STARTUP $phase ${DateTime.now().microsecondsSinceEpoch}',
    );
  }

  /// Bench builds: reports every stretch of 8 ms or more in which the main
  /// isolate ran no timer, i.e. was busy with synchronous work, as
  /// `CHUK_STALL <start epoch us> <length us> <last mark before it>`.
  static void watchStalls() {
    if (!kStartupTrace || _stallTimer != null) return;
    int last = DateTime.now().microsecondsSinceEpoch;
    final int stopAt = last + 4000000;
    _stallTimer = Timer.periodic(const Duration(milliseconds: 1), (Timer t) {
      final int now = DateTime.now().microsecondsSinceEpoch;
      if (now - last >= 8000) {
        startupTraceWrite('CHUK_STALL $last ${now - last} $_lastMark');
      }
      last = now;
      if (now > stopAt) t.cancel();
    });
  }

  /// Marks the end of the first frame (built and rasterized).
  static void watchFirstFrame() {
    if (!kStartupTrace) return;
    // Every frame of the first seconds: `CHUK_FRAME <build start epoch us>
    // <build us> <raster us>`.
    final int epoch0 = DateTime.now().microsecondsSinceEpoch;
    final int mono0 = Timeline.now;
    int frames = 0;
    late final void Function(List<FrameTiming>) onFrames;
    onFrames = (List<FrameTiming> timings) {
      for (final FrameTiming t in timings) {
        final int start =
            epoch0 + t.timestampInMicroseconds(FramePhase.buildStart) - mono0;
        startupTraceWrite(
          'CHUK_FRAME $start ${t.buildDuration.inMicroseconds} '
          '${t.rasterDuration.inMicroseconds}',
        );
      }
      frames += timings.length;
      if (frames > 40) {
        SchedulerBinding.instance.removeTimingsCallback(onFrames);
      }
    };
    SchedulerBinding.instance.addTimingsCallback(onFrames);
    WidgetsBinding.instance.addPostFrameCallback((_) => mark('first_frame'));
    unawaited(
      WidgetsBinding.instance.waitUntilFirstFrameRasterized.then(
        (_) => mark('first_raster'),
      ),
    );
  }

  /// The signed-in shell (chat list + composer) was mounted. "Usable" is the
  /// end of the first frame after the chat list has its rows.
  static void shellMounted() {
    if (!kStartupTrace || _shellSeen) return;
    _shellSeen = true;
    mark('shell_mounted');
    if (ChatStorageState.cacheLoaded || ChatStorageState.initialSyncComplete) {
      // The rows are there: this very frame is the usable one.
      mark('chat_list_ready');
      SchedulerBinding.instance.addPostFrameCallback((_) => _usable());
      return;
    }
    final Stopwatch waited = Stopwatch()..start();
    void check(Timer timer) {
      final bool listReady =
          ChatStorageState.cacheLoaded || ChatStorageState.initialSyncComplete;
      if (!listReady && waited.elapsed < const Duration(seconds: 20)) return;
      timer.cancel();
      if (!listReady) mark('chat_list_timeout');
      mark('chat_list_ready');
      SchedulerBinding.instance.addPostFrameCallback((_) => _usable());
      SchedulerBinding.instance.scheduleFrame();
    }

    Timer.periodic(const Duration(milliseconds: 1), check);
  }

  /// The login page was mounted (signed-out start). Counts as "usable" for
  /// a signed-out run.
  static void loginMounted() {
    if (!kStartupTrace) return;
    mark('login_mounted');
    SchedulerBinding.instance.addPostFrameCallback((_) => _usable());
  }

  /// Marks "usable" at the end of the next frame (bench floor runs).
  static void usableAfterNextFrame() {
    if (!kStartupTrace) return;
    SchedulerBinding.instance.addPostFrameCallback((_) => _usable());
  }

  static void _usable() {
    if (_usableSeen) return;
    _usableSeen = true;
    mark('usable');
    // The frame above is built; it is on screen once the raster thread is
    // done with it. Frame timings use the monotonic clock of the timeline.
    final int epochAtMark = DateTime.now().microsecondsSinceEpoch;
    final int monoAtMark = Timeline.now;
    late final void Function(List<FrameTiming>) onTimings;
    onTimings = (List<FrameTiming> timings) {
      for (final FrameTiming t in timings) {
        final int rasterEnd = t.timestampInMicroseconds(
          FramePhase.rasterFinish,
        );
        if (rasterEnd < monoAtMark) continue;
        SchedulerBinding.instance.removeTimingsCallback(onTimings);
        startupTraceWrite(
          'CHUK_STARTUP usable_raster ${epochAtMark + rasterEnd - monoAtMark}',
        );
        startupTraceMaybeExit();
        return;
      }
    };
    SchedulerBinding.instance.addTimingsCallback(onTimings);
  }
}
