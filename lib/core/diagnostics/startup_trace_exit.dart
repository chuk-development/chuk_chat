// lib/core/diagnostics/startup_trace_exit.dart
// Conditional export: the bench exit hook is native only.
export 'startup_trace_exit_stub.dart'
    if (dart.library.io) 'startup_trace_exit_io.dart';
