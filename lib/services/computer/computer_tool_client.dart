// lib/services/computer/computer_tool_client.dart
//
// Sends one `chat_tool` frame to the user's computer and waits for its
// `chat_tool_result` (docs/agents/BOX_FOR_CHATS.md §1.3,
// docs/WIRE_CONTRACT.md "Chat tools").
//
//  * The computer is the one [ComputerAvailability] picked: the cloud box,
//    or the user's PC after an explicit opt-in.
//  * The relay link of that computer may be down (no Agents view open).
//    The call then opens it: a pending call counts as work for
//    [AgentsBackgroundLink] (primary link), and [AgentsHostLinks] dials a
//    secondary link. It waits up to [linkWait] for `paired`.
//  * The host offline, the link closing mid-call or no answer in time: one
//    clear error result. The model goes on without the computer.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'package:chuk_chat/services/agents/agents_background_link.dart';
import 'package:chuk_chat/services/agents/agents_relay_client.dart';
import 'package:chuk_chat/services/agents/agents_relay_link.dart';
import 'package:chuk_chat/services/computer/computer_availability.dart';
import 'package:chuk_chat/services/computer/computer_tool_results.dart';

/// The answer of one call. [ok] false: [error] says why, in words for the
/// model.
@immutable
class ComputerCallResult {
  const ComputerCallResult({
    required this.ok,
    this.error,
    this.data = const <String, dynamic>{},
    this.offline = false,
  });

  factory ComputerCallResult.fromPayload(Map<String, dynamic> payload) {
    final bool ok = payload['ok'] == true;
    final Object? error = payload['error'];
    return ComputerCallResult(
      ok: ok,
      error: ok
          ? null
          : (error is String && error.isNotEmpty ? error : 'failed'),
      data: payload,
    );
  }

  final bool ok;
  final String? error;

  /// The whole `chat_tool_result` payload.
  final Map<String, dynamic> data;

  /// True when the computer could not be reached at all.
  final bool offline;
}

/// One file the computer sent back (`files[]` of a result).
@immutable
class ComputerFile {
  const ComputerFile({
    required this.name,
    required this.mime,
    required this.bytes,
  });

  final String name;
  final String mime;
  final Uint8List bytes;

  /// The files of [result], decoded. Rows that do not decode are skipped.
  static List<ComputerFile> fromResult(ComputerCallResult result) {
    final Object? raw = result.data['files'];
    if (raw is! List) return const <ComputerFile>[];
    final List<ComputerFile> out = <ComputerFile>[];
    for (final Object? row in raw) {
      if (row is! Map) continue;
      final Object? name = row['name'];
      final Object? data = row['data'];
      if (name is! String || data is! String) continue;
      try {
        out.add(
          ComputerFile(
            name: name,
            mime: row['mime_type'] is String
                ? row['mime_type'] as String
                : 'application/octet-stream',
            bytes: base64Decode(data),
          ),
        );
      } catch (_) {}
    }
    return out;
  }
}

/// Sends a frame to the paired computer. Tests replace it.
typedef ComputerFrameSender = Future<void> Function(
  String hostId,
  Map<String, dynamic> payload,
);

/// Finds the paired controller of a computer, or null while its link is
/// down. Tests replace it.
typedef ComputerLinkLookup = AgentsRelayController? Function(String hostId);

class ComputerToolClient {
  ComputerToolClient({
    ComputerLinkLookup? lookup,
    Stream<Map<String, dynamic>>? results,
    Duration? linkWait,
    Future<ComputerTarget?> Function()? target,
    void Function(String hostId)? wake,
  }) : _lookup = lookup ?? AgentsRelayLinks.instance.pairedControllerFor,
       _results = results ?? ComputerToolResults.stream,
       _linkWait = linkWait ?? const Duration(seconds: 10),
       _target = target ?? (() async => ComputerAvailability.instance.target),
       _wake = wake ?? _wakeLinks;

  static ComputerToolClient instance = ComputerToolClient();

  final ComputerLinkLookup _lookup;
  final Stream<Map<String, dynamic>> _results;
  final Duration _linkWait;
  final Future<ComputerTarget?> Function() _target;
  final void Function(String hostId) _wake;

  /// Calls in flight (see [ComputerToolResults.pendingCalls]).
  static int get pendingCalls => ComputerToolResults.pendingCalls;

  /// The text the model sees when the computer cannot be reached.
  static const String offlineMessage =
      'Error: your computer is not reachable right now (it may be '
      'restarting). Continue without it, or try again in a minute.';

  static void _wakeLinks(String hostId) {
    AgentsBackgroundLink.wake();
    // A secondary link (not the computer on screen) is redialled by
    // AgentsHostLinks on its own short tick; nothing to poke there.
  }

  /// Runs [tool] with [args] for [chatId] on the computer and waits up to
  /// [timeout] for the answer.
  Future<ComputerCallResult> call({
    required String tool,
    required String? chatId,
    Map<String, dynamic> args = const <String, dynamic>{},
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final ComputerTarget? target = await _target();
    if (target == null) {
      return const ComputerCallResult(
        ok: false,
        offline: true,
        error: 'no computer is set up for chats',
      );
    }
    ComputerToolResults.pendingCalls++;
    try {
      final AgentsRelayController? controller = await _paired(target.hostId);
      if (controller == null) {
        return const ComputerCallResult(
          ok: false,
          offline: true,
          error: offlineMessage,
        );
      }
      return await _send(controller, tool, chatId, args, timeout);
    } finally {
      ComputerToolResults.pendingCalls--;
    }
  }

  Future<AgentsRelayController?> _paired(String hostId) async {
    AgentsRelayController? controller = _lookup(hostId);
    if (controller != null) return controller;
    _wake(hostId);
    final Stopwatch clock = Stopwatch()..start();
    while (clock.elapsed < _linkWait) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      controller = _lookup(hostId);
      if (controller != null) return controller;
    }
    return null;
  }

  Future<ComputerCallResult> _send(
    AgentsRelayController controller,
    String tool,
    String? chatId,
    Map<String, dynamic> args,
    Duration timeout,
  ) async {
    final String callId = const Uuid().v4();
    final Completer<ComputerCallResult> done = Completer<ComputerCallResult>();
    final StreamSubscription<Map<String, dynamic>> sub = _results.listen((
      Map<String, dynamic> payload,
    ) {
      if (payload['call_id'] != callId || done.isCompleted) return;
      done.complete(ComputerCallResult.fromPayload(payload));
    });
    // The link closing mid-call (host restart, `executor_offline`) ends the
    // wait at once instead of after the whole timeout.
    void onState() {
      if (!controller.state.value.isPaired && !done.isCompleted) {
        done.complete(
          const ComputerCallResult(
            ok: false,
            offline: true,
            error: offlineMessage,
          ),
        );
      }
    }

    controller.state.addListener(onState);
    try {
      final Map<String, dynamic> frame = <String, dynamic>{
        'type': 'chat_tool',
        'call_id': callId,
        'chat_id': ?chatId,
        'tool': tool,
        'args': args,
      };
      try {
        await _sendFrame(controller, frame);
      } catch (_) {
        return const ComputerCallResult(
          ok: false,
          offline: true,
          error: offlineMessage,
        );
      }
      return await done.future.timeout(
        timeout,
        onTimeout: () => ComputerCallResult(
          ok: false,
          error:
              'Error: the computer did not answer within '
              '${timeout.inSeconds} s.',
        ),
      );
    } finally {
      controller.state.removeListener(onState);
      await sub.cancel();
    }
  }

  /// Test seam: how a frame leaves. Null uses the relay client.
  @visibleForTesting
  static Future<void> Function(
    AgentsRelayController controller,
    Map<String, dynamic> frame,
  )?
  sendOverride;

  static Future<void> _sendFrame(
    AgentsRelayController controller,
    Map<String, dynamic> frame,
  ) {
    final override = sendOverride;
    if (override != null) return override(controller, frame);
    if (controller is AgentsRelayClient) {
      return controller.sendControlFrame(frame);
    }
    throw StateError('this link cannot carry a chat tool frame');
  }

  /// Best effort: the user deleted [chatId], so the computer deletes its
  /// folder. No wait for a link: a folder nobody forgot goes after 30 days.
  Future<void> forget(String chatId) async {
    try {
      final ComputerTarget? target = await _target();
      if (target == null) return;
      final AgentsRelayController? controller = _lookup(target.hostId);
      if (controller == null) return;
      await _sendFrame(controller, <String, dynamic>{
        'type': 'chat_tool',
        'call_id': const Uuid().v4(),
        'chat_id': chatId,
        'tool': 'forget',
        'args': const <String, dynamic>{},
      });
    } catch (_) {}
  }
}
