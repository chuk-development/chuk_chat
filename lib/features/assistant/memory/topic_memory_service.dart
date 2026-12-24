/// The client of the topic memory frames (docs/agents/TOPIC_MEMORY.md, "Wire
/// frames"). Every request carries a `request_id` and the `agent_id`; the
/// answer comes back with the same id. The frames are sealed like every frame
/// of the paired app and go only to a host that names
/// [kTopicMemoryCapability].
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/features/agents/relay/agents_reply_frames.dart';
import 'package:chuk_chat/features/assistant/memory/memory_history_models.dart';
import 'package:chuk_chat/features/assistant/memory/topic_memory_models.dart';
import 'package:chuk_chat/core/errors/user_error.dart';

const String kTopicMemoryCapability = 'topic_memory';

/// The host keeps every state of the memory and can bring one back.
const String kMemoryVersionsCapability = 'memory_versions';

/// The host gives the names that the Sidekick knows, for dictation.
const String kMemoryNamesCapability = 'memory_names';

/// What the computer of the Sidekick can do right now.
enum MemoryHostState {
  /// The link is up, the computer has not yet said what it can do.
  connecting,
  offline,

  /// The host is older than the topic memory.
  unsupported,
  ready,
}

/// The computer the Sidekick runs on. Tests pass a fake.
abstract interface class TopicMemoryHost {
  ValueListenable<MemoryHostState> get state;

  /// What the computer said it can do. The last answer stays while it is
  /// offline, so that the screen does not change its shape.
  ValueListenable<Set<String>> get capabilities;
  Future<void> send(Map<String, dynamic> frame);
  void dispose();
}

/// [TopicMemoryHost] over the relay link of the computer [hostId]. A
/// Sidekick can live on another computer than the chat on screen, and that
/// computer can move between links, so the link is looked up on every change.
class RelayTopicMemoryHost implements TopicMemoryHost {
  RelayTopicMemoryHost(this.hostId, {this.patience = _patience}) {
    AgentsRelayLinks.instance.addListener(_follow);
    AgentsRelayLink.instance.hostId.addListener(_follow);
    _follow();
  }

  static const Duration _patience = Duration(seconds: 8);

  final String? hostId;

  /// How long a connected host may take to name its abilities before it
  /// counts as too old.
  final Duration patience;

  final ValueNotifier<MemoryHostState> _state = ValueNotifier<MemoryHostState>(
    MemoryHostState.offline,
  );
  final ValueNotifier<Set<String>> _capabilities = ValueNotifier<Set<String>>(
    const <String>{},
  );
  AgentsRelayLink? _link;
  AgentsRelayController? _controller;
  Timer? _silent;
  bool _gaveUp = false;

  @override
  ValueListenable<MemoryHostState> get state => _state;

  @override
  ValueListenable<Set<String>> get capabilities => _capabilities;

  void _follow() {
    final AgentsRelayLink link = AgentsRelayLinks.instance.linkFor(hostId);
    if (!identical(link, _link)) {
      _link?.controller.removeListener(_follow);
      _link = link..controller.addListener(_follow);
    }
    final AgentsRelayController? next = link.controller.value;
    if (!identical(next, _controller)) {
      _dropController();
      _controller = next;
      next?.state.addListener(_read);
      if (next is AgentsRelayClient) next.capabilities.addListener(_read);
    }
    _read();
  }

  void _dropController() {
    final AgentsRelayController? old = _controller;
    old?.state.removeListener(_read);
    if (old is AgentsRelayClient) old.capabilities.removeListener(_read);
    _controller = null;
    _silent?.cancel();
    _silent = null;
    _gaveUp = false;
  }

  void _read() {
    final AgentsRelayController? c = _controller;
    if (c is! AgentsRelayClient || !c.state.value.isPaired) {
      _silent?.cancel();
      _silent = null;
      _gaveUp = false;
      _state.value = MemoryHostState.offline;
      return;
    }
    final Set<String> can = c.capabilities.value;
    if (can.isNotEmpty) _capabilities.value = can;
    if (can.contains(kTopicMemoryCapability)) {
      _state.value = MemoryHostState.ready;
    } else if (can.isNotEmpty || _gaveUp) {
      _state.value = MemoryHostState.unsupported;
    } else {
      _state.value = MemoryHostState.connecting;
      _silent ??= Timer(patience, () {
        _gaveUp = true;
        _read();
      });
      return;
    }
    _silent?.cancel();
    _silent = null;
  }

  @override
  Future<void> send(Map<String, dynamic> frame) async {
    final AgentsRelayController? c = _controller;
    if (c is! AgentsRelayClient) throw const AgentsNotConnected();
    await c.sendControlFrame(frame);
  }

  @override
  void dispose() {
    AgentsRelayLinks.instance.removeListener(_follow);
    AgentsRelayLink.instance.hostId.removeListener(_follow);
    _link?.controller.removeListener(_follow);
    _dropController();
    _state.dispose();
    _capabilities.dispose();
  }
}

enum MemoryProblem { offline, unsupported, timeout, refused }

/// A request that did not work. [message] is for the user and carries no
/// content of the memory.
class TopicMemoryException implements UserFacingException {
  const TopicMemoryException(this.problem, this.message);

  final MemoryProblem problem;
  final String message;

  /// Empty for a refusal without words: [classifyError] then falls back.
  @override
  String get userMessage => message;

  @override
  String toString() => message;
}

/// What the user can do with one entry. The names are the wire names.
enum MemoryEditOp {
  edit('edit'),
  forget('forget'),
  move('move'),
  undo('undo'),

  /// Of two statements that disagree, `id` is right.
  resolve('resolve'),

  /// Two statements that seem to disagree are both right.
  keepBoth('keep_both');

  const MemoryEditOp(this.wire);
  final String wire;
}

class TopicMemoryService {
  TopicMemoryService({
    required this.agentId,
    required this.host,
    AgentsReplyFrames? frames,
    this.timeout = const Duration(seconds: 30),
  }) : _frames = frames ?? AgentsReplyFrames.instance;

  final String agentId;
  final TopicMemoryHost host;
  final AgentsReplyFrames _frames;
  final Duration timeout;
  final Random _random = Random.secure();

  /// The host changed the memory of this Sidekick. The event is the push.
  Stream<Map<String, dynamic>> get changed =>
      _frames.ofType('memory_changed').where((Map<String, dynamic> f) {
        final Object? id = f['agent_id'];
        return id == null || id == agentId;
      });

  Future<MemoryOverview> topics() async => MemoryOverview.fromJson(
    await _request(<String, dynamic>{'type': 'memory_topics'}),
  );

  Future<MemoryTopicDetail> topic(String path) async =>
      MemoryTopicDetail.fromJson(
        await _request(<String, dynamic>{'type': 'memory_topic', 'path': path}),
        path: path,
      );

  Future<List<MemoryFact>> search(String query) async => factsFromJson(
    (await _request(<String, dynamic>{
      'type': 'memory_search',
      'query': query,
    }))['facts'],
  );

  Future<void> edit(
    MemoryEditOp op,
    String id, {
    String? text,
    String? path,
  }) async {
    await _request(<String, dynamic>{
      'type': 'memory_edit',
      'op': op.wire,
      'id': id,
      'text': ?text,
      'path': ?path,
    }, needsOk: true);
  }

  // ---------------------------------------------------------- history --

  bool get hasHistory =>
      host.capabilities.value.contains(kMemoryVersionsCapability);

  /// The history, the newest entry first; of one topic with [path]. [before]
  /// is [MemoryVersionPage.next] of the last page.
  Future<MemoryVersionPage> versions({
    String? path,
    Object? before,
    int limit = 30,
  }) async => MemoryVersionPage.fromJson(
    await _request(<String, dynamic>{
      'type': 'memory_versions',
      'path': ?path,
      'before': ?before,
      'limit': limit,
    }),
  );

  Future<MemoryVersionDetail> version(String id, {String? path}) async =>
      MemoryVersionDetail.fromJson(
        await _request(<String, dynamic>{
          'type': 'memory_version',
          'id': id,
          'path': ?path,
        }),
        id: id,
      );

  /// Goes back, or with [dryRun] only says what that would do. A collision
  /// is an answer, not a failure: see [MemoryRestoreResult.blocked].
  Future<MemoryRestoreResult> restore(
    MemoryRestore step, {
    bool dryRun = false,
  }) async => MemoryRestoreResult.fromJson(
    await _request(
      <String, dynamic>{
        'type': 'memory_restore',
        ...step.toJson(dryRun: dryRun),
      },
      needsOk: true,
      isAnswer: (Map<String, dynamic> a) =>
          memoryMaps(a['collisions']).isNotEmpty,
    ),
  );

  /// The names the Sidekick knows, the most used first.
  Future<List<String>> names({int limit = 60}) async {
    final Object? names = (await _request(<String, dynamic>{
      'type': 'memory_names',
      'limit': limit,
    }))['names'];
    return <String>[
      if (names is List)
        for (final Object? n in names)
          if (n is String && n.trim().isNotEmpty) n.trim(),
    ];
  }

  /// [isAnswer] accepts an answer with `ok: false` that is not a failure.
  Future<Map<String, dynamic>> _request(
    Map<String, dynamic> frame, {
    bool needsOk = false,
    bool Function(Map<String, dynamic> answer)? isAnswer,
  }) async {
    switch (host.state.value) {
      case MemoryHostState.unsupported:
        throw const TopicMemoryException(
          MemoryProblem.unsupported,
          'The Sidekick program on your computer needs an update first.',
        );
      case MemoryHostState.offline:
        throw _offline;
      case MemoryHostState.connecting || MemoryHostState.ready:
        break;
    }
    final String id = List<String>.generate(
      12,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    // A link that drops ends the wait at once: the answer cannot come.
    final Completer<Map<String, dynamic>> lost =
        Completer<Map<String, dynamic>>();
    void watch() {
      if (host.state.value == MemoryHostState.offline && !lost.isCompleted) {
        lost.completeError(_offline);
      }
    }

    host.state.addListener(watch);
    final Map<String, dynamic> answer;
    try {
      answer = await Future.any(<Future<Map<String, dynamic>>>[
        _frames.request(
          <String, dynamic>{...frame, 'agent_id': agentId, 'request_id': id},
          replyType: '${frame['type']}_result',
          send: host.send,
          matches: (Map<String, dynamic> r) => r['request_id'] == id,
          timeout: timeout,
        ),
        lost.future,
      ]);
    } on TopicMemoryException {
      rethrow;
    } on AgentsReplyTimeout {
      throw const TopicMemoryException(
        MemoryProblem.timeout,
        'Your computer did not answer in time.',
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[topic-memory] send failed: ${e.runtimeType}');
      }
      throw _offline;
    } finally {
      host.state.removeListener(watch);
    }
    if (isAnswer != null && isAnswer(answer)) return answer;
    final Object? error = answer['error'];
    final bool refused =
        answer['ok'] == false ||
        (error is String && error.isNotEmpty) ||
        (needsOk && answer['ok'] != true);
    if (refused) {
      throw TopicMemoryException(
        MemoryProblem.refused,
        error is String && error.isNotEmpty ? error : '',
      );
    }
    return answer;
  }

  static const TopicMemoryException _offline = TopicMemoryException(
    MemoryProblem.offline,
    'Your computer is offline.',
  );
}
