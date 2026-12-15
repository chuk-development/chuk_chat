import 'package:flutter/foundation.dart';

/// Live editor callbacks, keyed by artifact handle.
final class ArtifactPendingEdits {
  final Map<String, Future<void> Function()> _pendingFlushers =
      <String, Future<void> Function()>{};

  /// Registers a callback that flushes pending in-memory edits for
  /// [artifactId] to storage. The chat-send pipeline calls
  /// [flushPendingEdits] right before assembling the request payload so the
  /// AI sees the latest scene. Safe to call repeatedly — the latest
  /// callback wins.
  void registerPendingFlusher(
    String artifactId,
    Future<void> Function() flush,
  ) {
    final id = artifactId.trim();
    if (id.isEmpty) return;
    _pendingFlushers[id] = flush;
  }

  /// Removes a previously registered flusher. Editors must call this from
  /// `dispose` so we don't hold dead callbacks across chat switches.
  /// Idempotent — no-op if [artifactId] was never registered or if a newer
  /// flusher has already replaced ours.
  void unregisterPendingFlusher(
    String artifactId, [
    Future<void> Function()? expected,
  ]) {
    final id = artifactId.trim();
    if (id.isEmpty) return;
    if (expected == null) {
      _pendingFlushers.remove(id);
      return;
    }
    final current = _pendingFlushers[id];
    if (identical(current, expected)) {
      _pendingFlushers.remove(id);
    }
  }

  /// Invokes every registered flusher and awaits them all. Used right
  /// before the chat-send pipeline serializes artifacts into the AI
  /// request payload so live editor scenes (e.g. excalidraw mid-drag) are
  /// committed to the latest snapshot. Per-flusher errors are swallowed
  /// so a stuck editor cannot block the user's send.
  Future<void> flushPendingEdits() async {
    if (_pendingFlushers.isEmpty) return;
    // Snapshot the values to a list so a flusher that unregisters itself
    // mid-flight doesn't mutate the iterable we're walking.
    final flushers = List<Future<void> Function()>.of(_pendingFlushers.values);
    for (final flush in flushers) {
      try {
        // Cap each flusher at 5s — a hung Supabase call (offline, race
        // with a freshly-created artifact, etc.) must never block the
        // outgoing chat request. Worst case the AI sees the previous
        // snapshot instead of the live one; that's recoverable, a
        // frozen chat is not.
        await flush().timeout(
          const Duration(seconds: 5),
          onTimeout: () {
            if (kDebugMode) {
              debugPrint('Pending-flush callback timed out (5s)');
            }
          },
        );
      } catch (error) {
        if (kDebugMode) {
          debugPrint('Pending-flush callback failed: ${error.runtimeType}');
        }
      }
    }
  }
}
