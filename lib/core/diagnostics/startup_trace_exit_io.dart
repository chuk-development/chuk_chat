// lib/core/diagnostics/startup_trace_exit_io.dart
import 'dart:async';
import 'dart:io' show Platform, exit, stdout;

/// Bench builds only: with `CHUK_STARTUP_EXIT=<ms>` in the environment the
/// process leaves that many milliseconds after the "usable" mark, so the
/// bench script can start the next cold run.
void startupTraceMaybeExit() {
  final String? raw = Platform.environment['CHUK_STARTUP_EXIT'];
  if (raw == null) return;
  final int ms = int.tryParse(raw) ?? 0;
  Timer(Duration(milliseconds: ms), () async {
    await stdout.flush();
    exit(0);
  });
}

/// Writes one bench line to stdout (bench builds only; see startup_trace.dart).
void startupTraceWrite(String line) => stdout.writeln(line);

/// Bench builds only: `CHUK_STARTUP_FLOOR=1` starts a trivial widget instead
/// of the app, in the same binary with every plugin linked. Its times are the
/// floor no Dart change can go below (scripts/bench_startup.sh).
bool startupTraceFloorRun() =>
    Platform.environment['CHUK_STARTUP_FLOOR'] == '1';
