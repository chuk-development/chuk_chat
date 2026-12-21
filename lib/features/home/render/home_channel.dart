// lib/features/home/render/home_channel.dart
//
// The one narrow line between a Home page and the app
// (docs/HOME_HTML.md §4). The loopback server (artifact_local_server.dart)
// routes three calls of the Home wrapper here:
//
//  * `POST …/msg`: one message from the page (`state` or `ask`), checked
//    and handed to [onMessage]. Anything else is dropped.
//  * `GET …/events?since=N`: a long poll. Returns the events after N, or
//    waits up to [pollWait] for one. A wrapper that fell too far behind
//    gets one `swap`.
//  * `GET …/page`: the current page for the frame (a `swap` loads it).
//
// Pure Dart: no Flutter, no dart:io. Tests drive it directly.

import 'dart:async';
import 'dart:convert';

/// The largest message the page may send.
const int kHomeMessageLimit = 64 * 1024;

typedef HomeMessageHandler = void Function(Map<String, dynamic> message);

class HomeChannel {
  HomeChannel({
    required this.page,
    required this.onMessage,
    this.pollWait = const Duration(seconds: 20),
    this.keep = 64,
  });

  /// The current page for the frame (with the CSP already in it).
  final String Function() page;
  final HomeMessageHandler onMessage;
  final Duration pollWait;

  /// How many events are kept for a wrapper that polls late.
  final int keep;

  int _seq = 0;
  final List<Map<String, dynamic>> _events = <Map<String, dynamic>>[];
  Completer<void>? _wake;
  bool _closed = false;

  bool get isClosed => _closed;

  /// The number of the newest event.
  int get seq => _seq;

  void _push(Map<String, dynamic> event) {
    if (_closed) return;
    _events.add(<String, dynamic>{...event, 'seq': ++_seq});
    if (_events.length > keep) _events.removeRange(0, _events.length - keep);
    final Completer<void>? wake = _wake;
    _wake = null;
    if (wake != null && !wake.isCompleted) wake.complete();
  }

  /// New widget states for the page; it draws them without a reload.
  void pushStates(Map<String, Map<String, dynamic>> states) {
    if (states.isEmpty) return;
    _push(<String, dynamic>{'t': 'state', 'states': states});
  }

  /// The page changed: the wrapper loads [page] in a hidden frame and shows
  /// it when it is ready. A swap makes the older events of no use.
  void swap() {
    _events.clear();
    _push(const <String, dynamic>{'t': 'swap'});
  }

  /// The events after [since]. Waits up to [pollWait] when there is none.
  Future<List<Map<String, dynamic>>> events(int since) async {
    if (_closed) return const <Map<String, dynamic>>[];
    List<Map<String, dynamic>> after() => <Map<String, dynamic>>[
      for (final Map<String, dynamic> e in _events)
        if ((e['seq'] as int) > since) e,
    ];
    final int oldest = _events.isEmpty ? _seq + 1 : _events.first['seq'] as int;
    if (since < oldest - 1) {
      // Fell behind: a swap catches up with everything.
      return <Map<String, dynamic>>[
        <String, dynamic>{'t': 'swap', 'seq': _seq},
      ];
    }
    List<Map<String, dynamic>> ready = after();
    if (ready.isNotEmpty) return ready;
    final Completer<void> wake = _wake ??= Completer<void>();
    await wake.future.timeout(pollWait, onTimeout: () {});
    ready = after();
    return ready;
  }

  /// One raw message body from the wrapper. Returns false when it was
  /// dropped (too large, not JSON, unknown kind, bad fields).
  bool receive(String body) {
    if (_closed || body.length > kHomeMessageLimit) return false;
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return false;
    }
    if (decoded is! Map) return false;
    final Map<String, dynamic> m = Map<String, dynamic>.from(decoded);
    switch (m['t']) {
      case 'state':
        final Object? id = m['id'];
        final Object? state = m['state'];
        if (id is! String || id.isEmpty || id.length > 40 || state is! Map) {
          return false;
        }
        onMessage(<String, dynamic>{
          't': 'state',
          'id': id,
          'state': Map<String, dynamic>.from(state),
        });
        return true;
      case 'ask':
        final Object? prompt = m['prompt'];
        if (prompt is! String || prompt.trim().isEmpty) return false;
        onMessage(<String, dynamic>{
          't': 'ask',
          'prompt': prompt.length > 4000 ? prompt.substring(0, 4000) : prompt,
        });
        return true;
    }
    return false;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _events.clear();
    final Completer<void>? wake = _wake;
    _wake = null;
    if (wake != null && !wake.isCompleted) wake.complete();
  }
}
