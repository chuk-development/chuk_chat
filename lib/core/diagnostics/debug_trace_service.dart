// lib/core/diagnostics/debug_trace_service.dart
//
// The event bus behind the debug panel (docs/FEATURES.md, "Debug panel").
//
// Off by default, per device. While off, every hook returns at its first
// line (`if (!on) return;`) and [traceRequest] hands the stream back as it
// is: nothing is collected, nothing is allocated. While on, the hooks in the
// chat paths (send, multiplex socket, Agents relay, tool loop, save) record
// typed events into bounded rings, and the panel listens on this service on
// its own: the chat never rebuilds for an event.
//
// Privacy: this is for the owner's own device and nothing leaves it. Still,
// no token, password or key is ever stored: tool arguments are masked by key
// name, every text is scrubbed of bearer tokens, JWTs and API keys, and
// message text is only ever a short truncated preview.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chuk_chat/features/chat/models/chat_stream_event.dart';
import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_client.dart';
import 'package:chuk_chat/features/agents/relay/agents_relay_link.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_models.dart';
import 'package:chuk_chat/core/network/multiplex_connection.dart';
import 'package:chuk_chat/core/network/multiplex_session.dart';

/// The debug panel's event bus. One instance per app.
class DebugTrace extends ChangeNotifier {
  DebugTrace._();

  /// The one instance. Tests may make their own with [DebugTrace.forTest].
  static DebugTrace instance = DebugTrace._();

  @visibleForTesting
  factory DebugTrace.forTest() => DebugTrace._();

  /// The device setting (SharedPreferences).
  static const String prefsKey = 'dev_debug_panel';

  /// Log lines kept. Older ones leave.
  static const int maxEntries = 400;

  /// Errors kept, apart from the log, so a burst of frames cannot push an
  /// error out of sight.
  static const int maxErrors = 150;

  /// Turns kept.
  static const int maxTurns = 30;

  /// A "send pressed" claims the next request only this long.
  static const Duration sendClaimWindow = Duration(seconds: 30);

  /// A request joins the chat's open turn when that turn moved this recently.
  static const Duration turnJoinWindow = Duration(minutes: 3);

  /// The panel is told about changes at most this often.
  static const Duration notifyInterval = Duration(milliseconds: 120);

  /// The check every hook makes first. False: no work at all.
  static bool get on => instance._enabled;

  /// On or off, for the settings switch and the panel host.
  final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);
  bool _enabled = false;
  bool _restored = false;

  final DebugRing<DebugEntry> _log = DebugRing<DebugEntry>(maxEntries);
  final DebugRing<DebugEntry> _errors = DebugRing<DebugEntry>(maxErrors);
  final DebugRing<DebugTurn> _turns = DebugRing<DebugTurn>(maxTurns);
  int _seq = 0;
  int _turnSeq = 0;
  DateTime? _sendPressedAt;
  String? _lastChatId;

  /// multiplex request id -> chat id, and client request id -> chat id, so a
  /// socket write or a server timing frame finds its turn. Bounded.
  final Map<String, String> _reqToChat = <String, String>{};
  final Map<String, String> _cridToChat = <String, String>{};
  static const int _maxIdMaps = 64;

  /// Open tool calls by call id.
  final Map<String, DebugToolSpan> _openTools = <String, DebugToolSpan>{};

  /// The live state of the two links, for the "Connection" section.
  String multiplexState = 'unknown';
  DateTime? multiplexSince;
  String? multiplexDetail;
  String relayState = 'unknown';
  DateTime? relaySince;
  String? relayDetail;
  int reconnects = 0;

  Timer? _notifyTimer;
  FlutterExceptionHandler? _prevFlutterOnError;
  bool Function(Object, StackTrace)? _prevPlatformOnError;
  bool _handlersInstalled = false;
  VoidCallback? _relayControllerListener;
  ValueListenable<AgentsRelayState>? _relayStateSource;
  VoidCallback? _relayStateListener;

  // ---------------------------------------------------------------------------
  // Switch
  // ---------------------------------------------------------------------------

  /// Reads the device setting once. Safe to call more than once.
  Future<void> restore() async {
    if (_restored) return;
    _restored = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(prefsKey) ?? false) _apply(true);
    } catch (_) {
      // No store (a test, a locked keystore): stays off.
    }
  }

  /// Turns the panel on or off and keeps the choice on this device.
  Future<void> setEnabled(bool value) async {
    _restored = true;
    _apply(value);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefsKey, value);
    } catch (_) {
      // The live switch still holds for the session.
    }
  }

  void _apply(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    if (value) {
      _installHandlers();
      // Where the socket stands right now; changes come from the hooks.
      final MultiplexConnection? socket = MultiplexSession.current;
      multiplexState = socket == null
          ? 'idle'
          : socket.hasActiveAuthToken
          ? 'ready'
          : 'connecting';
      multiplexSince = DateTime.now();
      if (!kFeatureAgents) relayState = 'n/a (not the Agents build)';
      _watchRelay();
    } else {
      _removeHandlers();
      _unwatchRelay();
      _clearData();
    }
    enabled.value = value;
    notifyListeners();
  }

  /// Turns it on without the store, for tests.
  @visibleForTesting
  void debugSetEnabled(bool value) => _apply(value);

  // ---------------------------------------------------------------------------
  // Read side (the panel)
  // ---------------------------------------------------------------------------

  /// Log lines, newest first, for [chatId] (null: all) plus lines that belong
  /// to no chat (connection, exceptions).
  List<DebugEntry> entries({String? chatId}) => _log
      .newestFirst()
      .where((e) => chatId == null || e.chatId == null || e.chatId == chatId)
      .toList(growable: false);

  /// Errors and warnings, newest first, same filter as [entries].
  List<DebugEntry> errors({String? chatId}) => _errors
      .newestFirst()
      .where((e) => chatId == null || e.chatId == null || e.chatId == chatId)
      .toList(growable: false);

  /// Turns, newest first, for [chatId] (null: all).
  List<DebugTurn> turns({String? chatId}) => _turns
      .newestFirst()
      .where((t) => chatId == null || t.chatId == chatId)
      .toList(growable: false);

  /// Empties the log, the errors and the turns. The switch stays.
  void clear() {
    _clearData();
    notifyListeners();
  }

  void _clearData() {
    _log.clear();
    _errors.clear();
    _turns.clear();
    _reqToChat.clear();
    _cridToChat.clear();
    _openTools.clear();
    _sendPressedAt = null;
  }

  // ---------------------------------------------------------------------------
  // Hooks. Each is a static one-liner at its call site and does nothing while
  // the panel is off.
  // ---------------------------------------------------------------------------

  /// The user pressed send (or a voice turn started). The next request of any
  /// chat within [sendClaimWindow] starts its turn at this moment, so a new
  /// chat whose id does not exist yet is covered too.
  static void sendPressed() {
    if (!on) return;
    instance._sendPressedAt = DateTime.now();
  }

  /// Wraps one request's event stream. Off: [events] itself, untouched.
  static Stream<ChatStreamEvent> traceRequest(
    Stream<ChatStreamEvent> events, {
    required String? chatId,
    required String route,
    String? modelId,
    String? providerSlug,
    String? purpose,
    int? pass,
    String? clientRequestId,
  }) {
    if (!on) return events;
    return instance._traceRequest(
      events,
      chatId: chatId,
      route: route,
      modelId: modelId,
      providerSlug: providerSlug,
      purpose: purpose,
      pass: pass,
      clientRequestId: clientRequestId,
    );
  }

  /// A point on [chatId]'s open turn ("payload built", "relay write").
  static void mark(String? chatId, String label, {String? detail}) {
    if (!on) return;
    final DebugTurn? turn = instance._openTurn(chatId);
    if (turn == null) return;
    turn.addMark(
      DebugMark(
        label: label,
        at: DateTime.now(),
        pass: turn.passes,
        detail: detail == null ? null : scrub(detail),
      ),
    );
    instance._changed();
  }

  /// The multiplex socket took request [reqId]; [clientRequestId] names the
  /// pass, so the request can be traced back to its chat.
  static void transportBound(String reqId, Object? clientRequestId) {
    if (!on) return;
    final DebugTrace t = instance;
    final String? chat = clientRequestId is String
        ? t._cridToChat[clientRequestId]
        : null;
    final String? resolved = chat ?? t._lastChatId;
    if (resolved == null) return;
    _put(t._reqToChat, reqId, resolved);
  }

  /// The chat frame of [reqId] went onto the socket.
  static void transportWrite(String reqId) {
    if (!on) return;
    mark(instance._reqToChat[reqId], 'socket write');
  }

  /// A `timing` frame of the server for [reqId] (api_server
  /// `routers/ai/multiplex.py`): `first_token` with `ttft_ms`, `complete`
  /// with `server_total_ms`, `preflight_ms`, `ttft_ms`, `generation_ms`,
  /// `upstream_total_ms`, `billing_ms`.
  static void serverTiming(String reqId, Object? data) {
    if (!on || data is! Map) return;
    final DebugTrace t = instance;
    final DebugTurn? turn = t._openTurn(t._reqToChat[reqId]);
    if (turn == null) return;
    final DateTime now = DateTime.now();
    final String? phase = data['phase']?.toString();
    if (phase == 'first_token') {
      final Duration? ttft = _ms(data['ttft_ms']);
      if (ttft != null) {
        turn.addMark(
          DebugMark(
            label: 'server ttft',
            at: now,
            pass: turn.passes,
            duration: ttft,
            server: true,
          ),
        );
      }
    } else if (phase == 'complete') {
      const List<(String, String)> parts = <(String, String)>[
        ('preflight_ms', 'server preflight'),
        ('ttft_ms', 'server ttft (model)'),
        ('generation_ms', 'server generation'),
        ('upstream_total_ms', 'server upstream total'),
        ('billing_ms', 'server billing'),
        ('server_total_ms', 'server total'),
      ];
      for (final (String key, String label) in parts) {
        final Duration? d = _ms(data[key]);
        if (d == null) continue;
        turn.addMark(
          DebugMark(
            label: label,
            at: now,
            pass: turn.passes,
            duration: d,
            server: true,
          ),
        );
      }
    }
    t._log.add(
      t._entry(
        DebugKind.timing,
        'server timing ${phase ?? '?'}',
        chatId: turn.chatId,
        detail: scrub(_compactMap(data)),
      ),
    );
    t._changed();
  }

  /// A state change of a link: `multiplex` or `relay`.
  static void connection(
    String link,
    String state, {
    String? detail,
    bool error = false,
  }) {
    if (!on) return;
    instance._connection(link, state, detail: detail, error: error);
  }

  /// One frame of an Agents run that belongs to [sessionKey]'s stream.
  static void agentsFrame(String sessionKey, AgentsRelayInbound event) {
    if (!on) return;
    instance._agentsFrame(sessionKey, event);
  }

  /// A client tool call started (chuk_chat's tool loop). The call is put on
  /// the turn of the chat that sent the last request.
  static void toolStarted(
    String callId,
    String name,
    Map<String, dynamic> args,
  ) {
    if (!on) return;
    final DebugTrace t = instance;
    final DebugTurn? turn = t._openTurn(t._lastChatId);
    final DebugToolSpan span = DebugToolSpan(
      id: callId,
      name: name,
      startedAt: DateTime.now(),
      args: summarizeArgs(args),
      pass: turn?.passes,
    );
    if (t._openTools.length >= _maxIdMaps) {
      t._openTools.remove(t._openTools.keys.first);
    }
    t._openTools[callId] = span;
    if (turn != null) {
      if (turn.tools.length < DebugTurn.maxTools) turn.tools.add(span);
      turn.state = DebugTurnState.tool;
      turn.lastActivity = span.startedAt;
    }
    t._log.add(
      t._entry(
        DebugKind.tool,
        'tool start $name',
        chatId: turn?.chatId,
        detail: span.args,
      ),
    );
    t._changed();
  }

  /// The client tool call [callId] ended.
  static void toolFinished(
    String callId, {
    required bool isError,
    String? result,
  }) {
    if (!on) return;
    final DebugTrace t = instance;
    final DebugToolSpan? span = t._openTools.remove(callId);
    if (span == null) return;
    span
      ..endedAt = DateTime.now()
      ..failed = isError
      ..resultPreview = result == null ? null : preview(result, 120);
    final DebugTurn? turn = t._turnOwning(span);
    if (turn != null) {
      turn.addMark(
        DebugMark(
          label: 'tool ${span.name}',
          at: span.startedAt,
          pass: span.pass,
          duration: span.duration,
          detail: span.args,
          level: isError ? DebugLevel.error : DebugLevel.info,
        ),
      );
      if (turn.tools.every((s) => !s.running)) {
        turn.state = DebugTurnState.waiting;
      }
    }
    final DebugEntry e = t._entry(
      DebugKind.tool,
      'tool ${isError ? 'error' : 'done'} ${span.name} '
      '${span.duration?.inMilliseconds ?? '?'} ms',
      chatId: turn?.chatId,
      detail: span.resultPreview,
      level: isError ? DebugLevel.error : DebugLevel.info,
    );
    t._log.add(e);
    if (isError) t._errors.add(e);
    t._changed();
  }

  /// An error in a chat path that does not travel through the event stream
  /// (an idle timeout, a failed save, an exception caught on the side).
  static void error(
    String? chatId,
    String source,
    String message, {
    String? code,
    bool warn = false,
  }) {
    if (!on) return;
    final DebugTrace t = instance;
    final DebugEntry e = t._entry(
      DebugKind.error,
      '$source${code == null ? '' : ' [$code]'}',
      chatId: chatId,
      detail: preview(message, 240),
      level: warn ? DebugLevel.warn : DebugLevel.error,
    );
    t._log.add(e);
    t._errors.add(e);
    final DebugTurn? turn = t._openTurn(chatId);
    if (turn != null && !warn) {
      turn
        ..errors += 1
        ..lastError = e.detail;
      turn.addMark(
        DebugMark(
          label: source,
          at: e.at,
          pass: turn.passes,
          detail: e.detail,
          level: DebugLevel.error,
        ),
      );
    }
    t._changed();
  }

  /// One HTTP call outside the chat stream: api.chuk.chat (models_info and
  /// the other REST routes), Supabase, MCP servers. Fed by
  /// `DebugHttpClient` and `DebugDioInterceptor`
  /// (lib/core/diagnostics/debug_http_client.dart).
  ///
  /// Only the method, [url] without its query, fragment and user info, the
  /// status, the time and the exception's type are kept: no header, no body,
  /// no query string. An error ([status] >= 400 or [errorType] set) goes to
  /// the errors list too.
  static void httpCall(
    String source,
    String method,
    Uri url, {
    int? status,
    required Duration elapsed,
    String? errorType,
  }) {
    if (!on) return;
    final DebugTrace t = instance;
    final bool failed = errorType != null || (status != null && status >= 400);
    final String outcome = status?.toString() ?? errorType ?? 'failed';
    final String type = errorType != null && status != null
        ? ' - $errorType'
        : '';
    final DebugEntry e = t._entry(
      failed ? DebugKind.error : DebugKind.http,
      '$source $method $outcome',
      detail: preview(
        '${httpTarget(url)} - ${elapsed.inMilliseconds} ms$type',
        240,
      ),
      level: failed ? DebugLevel.error : DebugLevel.info,
    );
    t._log.add(e);
    if (failed) t._errors.add(e);
    t._changed();
  }

  /// A new chat got its stored id: its turns move along.
  static void renameChat(String from, String to) {
    if (!on || from == to) return;
    for (final DebugTurn turn in instance._turns) {
      if (turn.chatId == from) turn.chatId = to;
    }
    if (instance._lastChatId == from) instance._lastChatId = to;
    instance._changed();
  }

  /// The chat was saved: on this device ([cloud] false) or to the cloud.
  static void saved(String chatId, {required bool cloud}) {
    if (!on) return;
    final DebugTrace t = instance;
    final DebugTurn? turn = t._openTurn(chatId);
    if (turn == null) return;
    final DateTime now = DateTime.now();
    turn.addMark(
      DebugMark(
        label: cloud ? 'saved (cloud)' : 'saved (device)',
        at: now,
        pass: turn.passes,
      ),
    );
    if (cloud && turn.state == DebugTurnState.done) {
      turn.state = DebugTurnState.saved;
    }
    t._log.add(
      t._entry(
        DebugKind.save,
        cloud ? 'saved to cloud' : 'saved on device',
        chatId: chatId,
      ),
    );
    t._changed();
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  Stream<ChatStreamEvent> _traceRequest(
    Stream<ChatStreamEvent> events, {
    required String? chatId,
    required String route,
    String? modelId,
    String? providerSlug,
    String? purpose,
    int? pass,
    String? clientRequestId,
  }) {
    final String chat = chatId ?? 'no-chat';
    final DateTime now = DateTime.now();
    if (chatId != null) _lastChatId = chatId;
    if (clientRequestId != null) _put(_cridToChat, clientRequestId, chat);

    DebugTurn? turn = _openTurn(chat);
    final bool joins =
        turn != null &&
        now.difference(turn.lastActivity) < turnJoinWindow &&
        purpose != 'title';
    if (!joins) {
      final DateTime? pressed = _sendPressedAt;
      final bool claim =
          pressed != null &&
          now.difference(pressed) < sendClaimWindow &&
          purpose != 'title';
      if (claim) _sendPressedAt = null;
      turn = DebugTurn(
        id: ++_turnSeq,
        chatId: chat,
        startedAt: claim ? pressed : now,
        route: route,
      );
      if (claim) {
        turn.addMark(DebugMark(label: 'send pressed', at: pressed));
      }
      _turns.add(turn);
    }
    final DebugTurn current = turn;
    current
      ..passes += 1
      ..purpose = purpose
      ..requestedModel = modelId ?? current.requestedModel
      ..requestedProvider = providerSlug ?? current.requestedProvider
      ..state = DebugTurnState.connecting;
    final int passNo = current.passes;
    current.addMark(
      DebugMark(
        label: 'request',
        at: now,
        pass: passNo,
        detail: [
          ?purpose,
          if (pass != null) 'pass $pass',
          ?modelId,
        ].join(' · '),
      ),
    );
    _log.add(
      _entry(
        DebugKind.request,
        'request p$passNo ($route)',
        chatId: chat,
        detail: '${modelId ?? '?'} via ${providerSlug ?? '?'}',
      ),
    );
    _changed();

    return events.transform(
      StreamTransformer<ChatStreamEvent, ChatStreamEvent>.fromHandlers(
        handleData: (event, sink) {
          _observe(current, event);
          sink.add(event);
        },
        handleError: (error, stack, sink) {
          _streamError(current, error.toString(), null);
          sink.addError(error, stack);
        },
      ),
    );
  }

  void _observe(DebugTurn turn, ChatStreamEvent event) {
    final DateTime now = DateTime.now();
    turn.lastActivity = now;
    if (turn.addFirst('first frame', now, detail: _eventName(event))) {
      if (turn.state == DebugTurnState.connecting) {
        turn.state = DebugTurnState.waiting;
      }
    }
    switch (event) {
      case ContentEvent(:final text):
        if (text.isEmpty) break;
        turn.contentChars += text.length;
        turn.addFirst('first content', now);
        turn.state = DebugTurnState.writing;
      case FinalContentEvent(:final text):
        turn.contentChars = text.length;
        turn.addFirst('final answer', now);
      case ReasoningEvent(:final text):
        if (text.isEmpty) break;
        turn.reasoningChars += text.length;
        turn.addFirst('first reasoning', now);
        if (turn.state != DebugTurnState.writing) {
          turn.state = DebugTurnState.thinking;
        }
      case MetaEvent(:final meta):
        final String? model = _nameOf(meta['model']);
        final String? provider = _nameOf(meta['provider']);
        if (model != null) turn.model = model;
        if (provider != null) turn.provider = provider;
        final Object? finish = meta['finish_reason'] ?? meta['stop_reason'];
        if (model != null || provider != null) {
          turn.addFirst(
            'meta',
            now,
            detail: '${model ?? '?'} · ${provider ?? '?'}',
          );
        }
        if (finish != null) {
          _log.add(
            _entry(
              DebugKind.frame,
              'finish ${preview('$finish', 40)}',
              chatId: turn.chatId,
            ),
          );
        }
      case UsageEvent(:final usage):
        turn.usage = Map<String, dynamic>.of(usage);
      case TpsEvent(:final tokensPerSecond):
        turn.tps = tokensPerSecond;
      case ToolCallsEvent(:final calls):
        turn.addMark(
          DebugMark(
            label: 'tool calls',
            at: now,
            pass: turn.passes,
            detail: calls.map((c) => c.name).join(', '),
          ),
        );
        _log.add(
          _entry(
            DebugKind.frame,
            'tool_calls x${calls.length}',
            chatId: turn.chatId,
            detail: calls.map((c) => c.name).join(', '),
          ),
        );
      case HeartbeatEvent(:final seq):
        turn.heartbeats++;
        if (turn.heartbeats == 1) {
          turn.addMark(
            DebugMark(
              label: 'first heartbeat',
              at: now,
              pass: turn.passes,
              detail: 'seq $seq',
            ),
          );
        }
      case ErrorEvent(:final message, :final code):
        _streamError(turn, message, code);
      case DoneEvent():
        turn.addMark(DebugMark(label: 'done', at: now, pass: turn.passes));
        if (turn.state != DebugTurnState.error) {
          turn.state = DebugTurnState.done;
        }
        _log.add(
          _entry(
            DebugKind.frame,
            'done p${turn.passes}',
            chatId: turn.chatId,
            detail:
                '${turn.contentChars} chars'
                '${turn.reasoningChars > 0 ? ', ${turn.reasoningChars} reasoning' : ''}',
          ),
        );
    }
    _changed();
  }

  void _streamError(DebugTurn turn, String message, String? code) {
    final DateTime now = DateTime.now();
    turn
      ..errors += 1
      ..lastError = preview(message, 240)
      ..state = DebugTurnState.error;
    turn.addMark(
      DebugMark(
        label: 'error${code == null ? '' : ' [$code]'}',
        at: now,
        pass: turn.passes,
        detail: turn.lastError,
        level: DebugLevel.error,
      ),
    );
    final DebugEntry e = _entry(
      DebugKind.error,
      'stream error${code == null ? '' : ' [$code]'}',
      chatId: turn.chatId,
      detail: turn.lastError,
      level: DebugLevel.error,
    );
    _log.add(e);
    _errors.add(e);
    _changed();
  }

  void _connection(
    String link,
    String state, {
    String? detail,
    bool error = false,
  }) {
    final DateTime now = DateTime.now();
    final String? clean = detail == null ? null : preview(detail, 200);
    if (link == 'multiplex') {
      if (multiplexState == 'lost' && state == 'connecting') reconnects++;
      multiplexState = state;
      multiplexSince = now;
      multiplexDetail = clean;
    } else {
      if ((relayState == 'closed' || relayState == 'error') &&
          state == 'connecting') {
        reconnects++;
      }
      relayState = state;
      relaySince = now;
      relayDetail = clean;
    }
    final DebugEntry e = _entry(
      DebugKind.connection,
      '$link $state',
      detail: clean,
      level: error ? DebugLevel.error : DebugLevel.info,
    );
    _log.add(e);
    if (error) _errors.add(e);
    _changed();
  }

  void _agentsFrame(String sessionKey, AgentsRelayInbound event) {
    final DebugTurn? turn = _openTurn(sessionKey);
    final DateTime now = DateTime.now();
    String label;
    String? detail;
    DebugLevel level = DebugLevel.info;
    switch (event) {
      case AgentsRelayTaskAck():
        label = 'host ack ${event.isHeld ? 'held' : 'rejected'}';
        detail = event.isHeld ? null : preview('${event.reason}', 120);
        if (!event.isHeld) level = DebugLevel.error;
        turn?.addFirst('host ack', now, detail: detail);
      case AgentsRelayHeartbeat():
        // Counted by the stream wrapper; a line per beat is noise.
        return;
      case AgentsRelayDelta():
        turn?.addFirst('first host delta', now);
        return;
      case AgentsRelayReasoning():
        turn?.addFirst('first host reasoning', now);
        return;
      case AgentsRelayMessage(:final text):
        label = 'agent note';
        detail = preview(text, 80);
      case AgentsRelayTool():
        label = 'host tool ${event.name} ${event.status ?? ''}'.trim();
        detail = [
          if (event.arguments != null) preview('${event.arguments}', 80),
          if (event.duration != null) '${event.duration?.inMilliseconds} ms',
          if (event.exitCode != null) 'exit ${event.exitCode}',
          if (event.timedOut) 'timed out',
        ].join(' · ');
        if (event.failed) level = DebugLevel.error;
        if (turn != null) _hostTool(turn, event, now);
      case AgentsRelaySubagent():
        label = 'subagent ${event.state}';
        detail = preview(event.title, 80);
      case AgentsRelayRunError(:final message):
        label = 'host run error';
        detail = preview(message, 240);
        level = DebugLevel.error;
      case AgentsRelayDone():
        label = 'host done ${event.reason ?? ''}'.trim();
        final DateTime? s = event.startedAt;
        final DateTime? f = event.finishedAt;
        final Duration? hostRun = s != null && f != null
            ? f.difference(s)
            : null;
        detail = [
          if (event.iterations != null) '${event.iterations} steps',
          if (event.tokensSpent != null) '${event.tokensSpent} tokens',
          if (hostRun != null) 'host run ${hostRun.inMilliseconds} ms',
          if (event.error != null) preview('${event.error}', 120),
        ].join(' · ');
        if (event.error != null) level = DebugLevel.error;
        if (turn != null && hostRun != null) {
          turn.addMark(
            DebugMark(
              label: 'host run',
              at: now,
              pass: turn.passes,
              duration: hostRun,
              server: true,
            ),
          );
        }
        if (turn != null && event.tokensSpent != null) {
          turn.usage = <String, dynamic>{
            ...?turn.usage,
            'total_tokens': event.tokensSpent,
            if (event.iterations != null) 'steps': event.iterations,
          };
        }
      case AgentsRelayFile():
        label = 'host file';
      default:
        label = 'frame ${_typeName(event)}';
    }
    final DebugEntry e = _entry(
      DebugKind.frame,
      label,
      chatId: sessionKey,
      detail: detail == null || detail.isEmpty ? null : scrub(detail),
      level: level,
    );
    _log.add(e);
    if (level == DebugLevel.error) {
      _errors.add(e);
      if (turn != null) {
        turn.addMark(
          DebugMark(
            label: label,
            at: now,
            pass: turn.passes,
            detail: e.detail,
            level: level,
          ),
        );
      }
    }
    _changed();
  }

  void _hostTool(DebugTurn turn, AgentsRelayTool event, DateTime now) {
    final bool started =
        event.status == 'running' ||
        event.status == 'started' ||
        event.status == 'pending';
    final String id =
        event.callId ?? '${event.name}@${now.microsecondsSinceEpoch}';
    if (started) {
      final DebugToolSpan span = DebugToolSpan(
        id: id,
        name: event.name,
        startedAt: event.startedAt ?? now,
        args: event.arguments == null
            ? null
            : preview('${event.arguments}', 80),
        pass: turn.passes,
      );
      if (turn.tools.length < DebugTurn.maxTools) turn.tools.add(span);
      turn.state = DebugTurnState.tool;
      return;
    }
    DebugToolSpan? span;
    for (final DebugToolSpan s in turn.tools) {
      if (s.id == id && s.running) span = s;
    }
    if (span == null) {
      final Duration? d = event.duration;
      span = DebugToolSpan(
        id: id,
        name: event.name,
        startedAt: event.startedAt ?? (d == null ? now : now.subtract(d)),
        args: event.arguments == null
            ? null
            : preview('${event.arguments}', 80),
        pass: turn.passes,
      );
      if (turn.tools.length < DebugTurn.maxTools) turn.tools.add(span);
    }
    span
      ..endedAt = event.completedAt ?? now
      ..reported = event.duration
      ..failed = event.failed
      ..resultPreview = event.result == null
          ? null
          : preview('${event.result}', 120);
    turn.addMark(
      DebugMark(
        label: 'tool ${event.name}',
        at: span.startedAt,
        pass: turn.passes,
        duration: span.duration,
        detail: span.args,
        level: event.failed ? DebugLevel.error : DebugLevel.info,
      ),
    );
    if (turn.tools.every((s) => !s.running)) {
      turn.state = DebugTurnState.waiting;
    }
  }

  DebugTurn? _openTurn(String? chatId) {
    if (chatId == null) return null;
    for (final DebugTurn turn in _turns.newestFirst()) {
      if (turn.chatId == chatId) return turn.open ? turn : null;
    }
    return null;
  }

  DebugTurn? _turnOwning(DebugToolSpan span) {
    for (final DebugTurn turn in _turns.newestFirst()) {
      if (turn.tools.contains(span)) return turn;
    }
    return null;
  }

  DebugEntry _entry(
    DebugKind kind,
    String label, {
    String? chatId,
    String? detail,
    DebugLevel level = DebugLevel.info,
  }) => DebugEntry(
    seq: ++_seq,
    at: DateTime.now(),
    kind: kind,
    label: label,
    chatId: chatId,
    detail: detail,
    level: level,
  );

  /// Coalesces change notes: at most one per [notifyInterval].
  void _changed() {
    if (_notifyTimer != null) return;
    _notifyTimer = Timer(notifyInterval, () {
      _notifyTimer = null;
      if (_enabled) notifyListeners();
    });
  }

  void _installHandlers() {
    if (_handlersInstalled) return;
    _handlersInstalled = true;
    final FlutterExceptionHandler? prevFlutter = FlutterError.onError;
    _prevFlutterOnError = prevFlutter;
    FlutterError.onError = _onFlutterError;
    final bool Function(Object, StackTrace)? prevPlatform =
        PlatformDispatcher.instance.onError;
    _prevPlatformOnError = prevPlatform;
    PlatformDispatcher.instance.onError = _onPlatformError;
  }

  void _removeHandlers() {
    if (!_handlersInstalled) return;
    _handlersInstalled = false;
    // Only put the old handler back when nobody replaced ours meanwhile.
    if (FlutterError.onError == _onFlutterError) {
      FlutterError.onError = _prevFlutterOnError;
    }
    if (PlatformDispatcher.instance.onError == _onPlatformError) {
      PlatformDispatcher.instance.onError = _prevPlatformOnError;
    }
    _prevFlutterOnError = null;
    _prevPlatformOnError = null;
  }

  void _onFlutterError(FlutterErrorDetails details) {
    _recordException('flutter', details.exception);
    final FlutterExceptionHandler? prev = _prevFlutterOnError;
    if (prev != null) {
      prev(details);
    } else {
      FlutterError.presentError(details);
    }
  }

  bool _onPlatformError(Object error, StackTrace stack) {
    _recordException('uncaught', error);
    final bool Function(Object, StackTrace)? prev = _prevPlatformOnError;
    return prev == null ? false : prev(error, stack);
  }

  void _recordException(String source, Object error) {
    if (!_enabled) return;
    final DebugEntry e = _entry(
      DebugKind.error,
      'exception ($source) ${error.runtimeType}',
      detail: preview('$error', 240),
      level: DebugLevel.error,
    );
    _log.add(e);
    _errors.add(e);
    _changed();
  }

  void _watchRelay() {
    if (!kFeatureAgents) return;
    final ValueNotifier<AgentsRelayController?> controller =
        AgentsRelayLink.instance.controller;
    void onController() => _bindRelayState(controller.value);
    _relayControllerListener = onController;
    controller.addListener(onController);
    _bindRelayState(controller.value);
  }

  void _bindRelayState(AgentsRelayController? controller) {
    final ValueListenable<AgentsRelayState>? old = _relayStateSource;
    final VoidCallback? oldListener = _relayStateListener;
    if (old != null && oldListener != null) old.removeListener(oldListener);
    _relayStateSource = null;
    _relayStateListener = null;
    if (controller == null) {
      if (_enabled) _connection('relay', 'none');
      return;
    }
    final ValueListenable<AgentsRelayState> source = controller.state;
    void onState() {
      final AgentsRelayState s = source.value;
      _connection(
        'relay',
        s.phase.name,
        detail: s.detail,
        error: s.phase == AgentsRelayPhase.error,
      );
    }

    _relayStateSource = source;
    _relayStateListener = onState;
    source.addListener(onState);
    onState();
  }

  void _unwatchRelay() {
    final VoidCallback? c = _relayControllerListener;
    if (c != null) AgentsRelayLink.instance.controller.removeListener(c);
    _relayControllerListener = null;
    final ValueListenable<AgentsRelayState>? s = _relayStateSource;
    final VoidCallback? l = _relayStateListener;
    if (s != null && l != null) s.removeListener(l);
    _relayStateSource = null;
    _relayStateListener = null;
  }

  static void _put(Map<String, String> map, String key, String value) {
    if (map.length >= _maxIdMaps && !map.containsKey(key)) {
      map.remove(map.keys.first);
    }
    map[key] = value;
  }

  static Duration? _ms(Object? value) =>
      value is num ? Duration(microseconds: (value * 1000).round()) : null;

  static String? _nameOf(Object? value) {
    if (value is String && value.isNotEmpty) return value;
    if (value is Map) {
      final Object? v = value['id'] ?? value['slug'] ?? value['name'];
      if (v is String && v.isNotEmpty) return v;
    }
    return null;
  }

  static String _eventName(ChatStreamEvent e) => switch (e) {
    ContentEvent() => 'content',
    FinalContentEvent() => 'final',
    ReasoningEvent() => 'reasoning',
    UsageEvent() => 'usage',
    MetaEvent() => 'meta',
    TpsEvent() => 'tps',
    ToolCallsEvent() => 'tool_calls',
    ErrorEvent() => 'error',
    HeartbeatEvent() => 'heartbeat',
    DoneEvent() => 'done',
  };

  static String _typeName(Object o) {
    final String n = o.runtimeType.toString();
    return n.startsWith('AgentsRelay') ? n.substring(11) : n;
  }

  static String _compactMap(Map<dynamic, dynamic> m) => m.entries
      .where((e) => e.value != null)
      .map((e) {
        final Object? v = e.value;
        final String s = v is double ? v.toStringAsFixed(0) : '$v';
        return '${e.key}=$s';
      })
      .join(' ');
}

// -----------------------------------------------------------------------------
// Privacy helpers
// -----------------------------------------------------------------------------

final RegExp _secretKey = RegExp(
  r'(token|password|passwd|secret|authorization|api[_-]?key|cookie|credential|session)',
  caseSensitive: false,
);

final List<RegExp> _secretValues = <RegExp>[
  RegExp(r'Bearer\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false),
  // JWT: three base64url parts, the first starting with eyJ.
  RegExp(r'eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}'),
  // Provider keys (sk-…, sk-mel-…, ghp_…, xox…-).
  RegExp(
    r'\b(sk-[A-Za-z0-9_-]{12,}|gh[pousr]_[A-Za-z0-9]{20,}|xox[abpr]-[A-Za-z0-9-]{10,})',
  ),
];

// A path segment that looks like a secret: long, letters and digits mixed
// (an MCP URL such as `/api/mcp/s/<key>/mcp`). UUIDs stay, they are ids.
final RegExp _secretSegment = RegExp(
  r'^(?=.*[0-9])(?=.*[A-Za-z])[A-Za-z0-9_.~-]{24,}$',
);
final RegExp _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// [url] as `host[:port]/path`: no scheme, user info, query or fragment, and
/// path segments that look like keys replaced by `***`.
String httpTarget(Uri url) {
  final String port = url.hasPort ? ':${url.port}' : '';
  final String path = url.pathSegments
      .map(
        (String s) =>
            _secretSegment.hasMatch(s) && !_uuid.hasMatch(s) ? '***' : s,
      )
      .join('/');
  return scrub('${url.host}$port/$path');
}

/// [text] with bearer tokens, JWTs and API keys replaced by `***`.
String scrub(String text) {
  String out = text;
  for (final RegExp r in _secretValues) {
    out = out.replaceAll(r, '***');
  }
  return out;
}

/// [text] on one line, scrubbed, at most [max] characters.
String preview(String text, [int max = 80]) {
  final String flat = scrub(text.replaceAll(RegExp(r'\s+'), ' ').trim());
  return flat.length <= max ? flat : '${flat.substring(0, max - 1)}…';
}

/// Tool arguments as `key=value` pairs, values cut short and secret keys
/// masked by name.
String summarizeArgs(Map<String, dynamic> args, [int max = 100]) {
  final String joined = args.entries
      .map((e) {
        if (_secretKey.hasMatch(e.key)) return '${e.key}=***';
        final Object? v = e.value;
        final String s = v is String ? v : '$v';
        return '${e.key}=${preview(s, 40)}';
      })
      .join(' ');
  return preview(joined, max);
}
