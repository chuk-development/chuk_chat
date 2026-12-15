import 'dart:async';

import 'package:chuk_chat/core/diagnostics/diagnostics_log_service.dart';

/// Serializes changes to rows that can acquire new primary keys.
final class ArtifactRowLock {
  /// How long an operation waits for the row lock before it goes ahead
  /// anyway, so one hung request cannot freeze every artifact operation.
  static const Duration _rowLockWait = Duration(seconds: 20);

  final Object _rowLockZoneKey = Object();
  Future<void> _rowLockTail = Future<void>.value();
  Object? _rowLockHolder;

  /// A worker spawned inside the lock must queue like any other writer.
  void runOutside(void Function() worker) =>
      runZoned(worker, zoneValues: {_rowLockZoneKey: null});

  /// Runs [body] while no other artifact row operation of this device runs.
  ///
  /// Re-sealing a legacy row changes its primary key. Every path that
  /// resolves a row id and then reads or writes by it — loads that fill the
  /// caches, writes, the re-seal worker — runs under this lock, so none of
  /// them acts on a row id another one just moved. Re-entrant: a call made
  /// from inside the section it belongs to runs straight away. A waiter
  /// gives up waiting after [_rowLockWait] and goes ahead.
  Future<T> run<T>(Future<T> Function() body) {
    final holder = _rowLockHolder;
    if (holder != null && identical(Zone.current[_rowLockZoneKey], holder)) {
      return body();
    }
    final previous = _rowLockTail;
    final release = Completer<void>();
    _rowLockTail = release.future;
    final token = Object();
    return previous
        .timeout(_rowLockWait, onTimeout: _onRowLockTimeout)
        .then((_) {
          _rowLockHolder = token;
          return runZoned(body, zoneValues: {_rowLockZoneKey: token});
        })
        .whenComplete(() {
          if (identical(_rowLockHolder, token)) _rowLockHolder = null;
          release.complete();
        });
  }

  static void _onRowLockTimeout() {
    unawaited(
      DiagnosticsLogService.warning(
        'artifact',
        'Artifact row lock wait timed out; continuing',
        data: {'waitMs': _rowLockWait.inMilliseconds},
      ),
    );
  }
}
