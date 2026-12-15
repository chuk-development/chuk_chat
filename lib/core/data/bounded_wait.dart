// lib/core/data/bounded_wait.dart
import 'dart:async';

/// Waits for [future], but never longer than [cap].
///
/// Returns true when [future] finished in time, false when the cap ran out
/// first. An error of [future] counts as finished and is not rethrown: the
/// caller only wants to know whether to go on waiting. [future] keeps running
/// after a timeout. Used by main() to hold the first frame briefly for the
/// local chat list (CHAT-227).
Future<bool> waitAtMost(Future<void> future, Duration cap) {
  final Completer<bool> done = Completer<bool>();
  final Timer timer = Timer(cap, () {
    if (!done.isCompleted) done.complete(false);
  });
  future.then<void>(
    (_) {
      timer.cancel();
      if (!done.isCompleted) done.complete(true);
    },
    onError: (Object _) {
      timer.cancel();
      if (!done.isCompleted) done.complete(true);
    },
  );
  return done.future;
}
